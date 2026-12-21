# frozen_string_literal: true

require "concurrent"
require "pathname"
require "strscan"
require_relative "safe_path"

module RailsAiContext
  # Rewrites a path so it means the same thing on another machine. What is
  # generated here ends up in .ai-context.json, which the app commits: an
  # absolute path is wrong on every other checkout, wrong again after a Ruby
  # or gem upgrade, and it carries the generating developer's home directory
  # into the repository. App paths go app-relative; gem paths keep the gem
  # and version and drop the install prefix.
  #
  # Distinct from PathResolver, which answers where a kind of app code lives.
  module PortablePath
    module_function

    def relativize(path, root)
      path = path.to_s
      root = root.to_s
      return path.delete_prefix("#{root}/") if !root.empty? && path.start_with?("#{root}/")

      # A realpath'd file is under the root's real spelling when the root is reached through a link.
      real_root = !root.empty? && current_real_root(root)
      return path.delete_prefix("#{real_root}/") if real_root && real_root != root && path.start_with?("#{real_root}/")

      gem_roots.each do |gem_root|
        return path.delete_prefix(gem_root) if path.start_with?(gem_root)
      end

      enclosing = enclosing_relative(path, root)
      return enclosing if enclosing

      gem_checkouts.each do |dir, name|
        return File.join(name, path.delete_prefix(dir)) if path.start_with?(dir)
      end
      path
    end

    # Marker on a path that is relative to a gem, not to the app root.
    GEM_MARKER = "gem:"

    # The form for a field a reader resolves against the app root - a model's
    # file in .ai-context.json, say. A gem-owned path is not there, and the
    # bare relative form ("doorkeeper-5.9.6/lib/...") does not say so.
    def relativize_marked(path, root)
      relative = relativize(path, root)
      return relative if relative == path.to_s

      gem_path?(path, root) ? "#{GEM_MARKER}#{relative}" : relative
    end

    # The way back, for a reader that has to open the file a carried path
    # names. A marked path belongs to a gem and joining it to the app root
    # opens nothing, which is how a gem-owned model lost its structure and its
    # callback bodies. Returns nil when there is no path to open.
    def resolve(carried, root)
      carried = carried.to_s
      return nil if carried.empty?
      return carried if SafePath.absolute?(carried)

      unless carried.start_with?(GEM_MARKER)
        return root.to_s.empty? ? carried : File.join(root.to_s, carried)
      end

      within_gem = carried.delete_prefix(GEM_MARKER)
      gem_roots.map { |gem_root| File.join(gem_root, within_gem) }
               .find { |path| File.exist?(path) } ||
        gem_checkouts.filter_map { |dir, name|
          File.join(dir, within_gem.delete_prefix("#{name}/")) if within_gem.start_with?("#{name}/")
        }.find { |path| File.exist?(path) } ||
        File.join(gem_roots.first.to_s, within_gem)
    end

    # True when relativize answers this path against a gem prefix rather than
    # against the app root.
    def gem_path?(path, root)
      path = path.to_s
      root = root.to_s
      return false if !root.empty? && path.start_with?("#{root}/")
      return true if gem_roots.any? { |gem_root| path.start_with?(gem_root) }
      return false if enclosing_relative(path, root)

      gem_checkouts.any? { |dir, _name| path.start_with?(dir) }
    end

    # The relative form, or nil for a path no portable form names: the
    # context is committed, so an absolute path is never carried.
    def portable(path, root)
      relative = relativize(path, root)
      relative unless SafePath.absolute?(relative)
    end

    # For free text such as an exception message, which names a file by its
    # absolute path, often through the resolved form of the root (/private/tmp).
    def relativize_text(text, root)
      root = root.to_s
      return text.to_s if root.empty?

      real = File.realpath(root) rescue root
      prefixes = [ root, real ].uniq.sort_by { |prefix| -prefix.length }.map { |prefix| Regexp.escape(prefix) }
      alternation = prefixes.join("|")
      text.to_s
        .gsub(%r{(\A|[\s"'`(:\[=,])(?:#{alternation})/}, '\1')
        .gsub(%r{(\A|[\s"'`(:\[=,])(?:#{alternation})(?=\z|[\s"'`)\],;:])}, '\1.')
    end

    # Paths of any OS: a separator is / or \ (doubled where JSON escapes it), and a Windows path starts at its drive.
    PATH_TAIL = %r{(?:[^\s'"`:,/\\]+[/\\]+)*([^\s'"`:,/\\]+)}
    # A path that starts with / is a Unix one, where \ is no separator but a regex escape
    # (/\d+\s*/), so it ends the path. One at a drive or at \\ or \/ (UNC, escaped JSON) takes both.
    ABSOLUTE_PATH = %r{
      (?<![\w.:/\\~])/+(?:[^\s'"`:,/\\]+/+)+[^\s'"`:,/\\]+
      | (?:(?<![\w.:/\\~])[A-Za-z]:|(?<![^\s'"`,;=()\[\]{}<>|])(?=\\[/\\]))[/\\]+(?:[^\s'"`:,/\\]+[/\\]+)+[^\s'"`:,/\\]+
    }x
    # Below a known root, a folder may hold an inner space when the file it leads to exists.
    SPACED_NAME = %r{[^\s'"`:,/\\](?:[^\n'"`:,/\\]*[^\s'"`:,/\\])?}
    SPACED_FOLDER = %r{#{SPACED_NAME}[/\\]}
    FILE_NAME = %r{[^\s'"`:,/\\]+\.\w+(?![^\s'"`:,/\\]*[/\\])}
    # PATH_MAX: no file has a longer path, so a folder run past it is never checked.
    PATH_LIMIT = 4096
    # A folder that holds people's home folders, wherever it sits in a path.
    HOME_WORD = /(?i:Users|home|Documents and Settings)/
    # A web URL's scheme and //, whose path is on another machine. Any other scheme (ssh, sftp,
    # smb, an editor's) can name a file here, so its path is read like any other.
    WEB_URL = %r{
      (?<=\b[Hh][Tt][Tt][Pp]:|\b[Hh][Tt][Tt][Pp][Ss]:|\b[Ff][Tt][Pp]:|\b[Ww][Ss]:|\b[Ww][Ss][Ss]:)(?:\\?/){2}
    }x
    # Where a path starts: after a blank, a quote or a bracket, after file:// or a colon that is no
    # web URL's, never inside another path. A separator may be JSON-escaped (\/, \\). A folder
    # before a home folder holds none of these, so a try that fails never starts again inside the
    # same path and the scan stays linear.
    PATH_START = %r{
      (?:(?<![^\s'"`,;=()\[\]{}<>|])|(?<=://|:\\/\\/)|(?<=[^/\\]:)(?!#{WEB_URL})(?=(?:\\?/|\\{1,2}){1,2}[^/\\]))
    }x
    # The host after a scheme's //, which may hold a user, a port or brackets (git@host:2222, [::1]).
    AUTHORITY = %r{(?<=:)(?:\\?/){2}[^\s'"`/\\,;=(){}<>|]*+(?=[/\\])}
    PREFIX_FOLDER = %r{[^\s'"`:,;=()\[\]{}<>|/\\]+}
    # One word of a person's name: an apostrophe or a dot inside it (O'Brien, jane.doe) is
    # part of it, one at its end before a sentence goes on is not.
    NAME_WORD = %r{\.*[^\s'"`:,;=()\[\]{}<>|/\\.]+(?:[.']+[^\s'"`:,;=()\[\]{}<>|/\\.']+)*(?:[.']+(?=[/\\]))?}
    # A word that goes on with the sentence after a bare home folder: a name never runs into one.
    SENTENCE_WORD = /(?:is|are|was|were|be|been|not|no|and|or|but|by|for|from|in|into|on|at|of|to|with|while|when|where|which|that|the|then|than|as|if|so|because|after|before|until|does|did|has|have|had|can|cannot|could|would|should|will|must|may)(?=[\s'"`:,;.()\[\]{}<>|]|\z)/
    # Anyone's home folder on any OS, under any prefix (/Volumes/<disk>, /System/Volumes/Data,
    # /mnt/c, /var, a drive, a URL's host), up to the folder after a Users or home folder.
    HOME_AT = %r{
      #{PATH_START}
      (?:[A-Za-z]:|#{AUTHORITY})?
      (?:[/\\]+(?!#{HOME_WORD}[/\\])(?:(?i:Volumes)[/\\]+(?!#{HOME_WORD}[/\\])#{SPACED_NAME}(?=[/\\])|#{PREFIX_FOLDER}))*+
      [/\\]+#{HOME_WORD}[/\\]+
    }x
    # That folder is a person's name, which may hold spaces, so it runs across blanks until
    # another path starts. In a path it runs to the next separator whatever words it holds.
    NAME_RUN = %r{[\ \t]++(?!["'`(]?(?:[/\\]|[A-Za-z]:[/\\]))}
    HOME_FOLDER = %r{#{HOME_AT}(?>#{NAME_WORD}(?:#{NAME_RUN}#{NAME_WORD})*)}
    # Named bare, it also stops where the sentence goes on (/home/deploy is not writable).
    HOME_BARE = %r{#{HOME_AT}(?>#{NAME_WORD}(?:#{NAME_RUN}(?!#{SENTENCE_WORD})#{NAME_WORD})*)}
    # What may follow a whole home folder named bare: a sentence's dots, then its end.
    BARE_END = %r{[/\\]*+(?=\.*(?:[\s'"`:,;()\[\]{}<>|]|\z))}
    private_constant :PATH_TAIL, :ABSOLUTE_PATH, :SPACED_NAME, :SPACED_FOLDER, :FILE_NAME, :PATH_LIMIT,
                     :HOME_WORD, :WEB_URL, :PATH_START, :AUTHORITY, :PREFIX_FOLDER, :NAME_WORD, :SENTENCE_WORD,
                     :HOME_AT, :NAME_RUN, :HOME_FOLDER, :HOME_BARE, :BARE_END

    # For free text that leaves the machine or goes into the committed context,
    # such as an exception message: a file in the app is named from its root, a
    # gem's from the gem (base_names: true names it by its base name too), any
    # other by its base name, and a home folder itself as ~, so no user name or
    # install prefix is carried. The roots and home folders go by whole name
    # first, since a space in one (/home/John Doe) breaks the folder run before it.
    def portable_text(text, root, base_names: false)
      text = relativize_text(utf8(text), root)
      text = gem_relative_text(text) unless base_names
      homes = CLI::AppRoot.home_dirs.map { |dir| utf8(dir.dup.force_encoding(Encoding.find("filesystem"))) }
      roots = [ *homes, *Gem.path, Gem.dir ].map { |dir| utf8(dir) }.reject { |dir| dir.empty? || dir == "/" }
      known = roots.uniq.sort_by { |dir| -dir.length }.map { |dir| Regexp.escape(dir) }
      any_root = /#{[ *known, HOME_FOLDER ].join("|")}/
      text = existing_files_by_name(text, %r{(?:#{any_root})[/\\]})
      text = text.gsub(%r{(?:#{any_root})[/\\]+#{PATH_TAIL}}) { |path| last_piece(path) }
      home_names = homes.map(&:to_s).reject(&:empty?).map { |dir| Regexp.escape(dir) }
      text = text.gsub(/(?:#{[ *home_names, HOME_BARE ].join("|")})#{BARE_END}/, "~")
      text.gsub(ABSOLUTE_PATH) { |path| last_piece(path) }
    end

    # Read as UTF-8, so a message in another encoding, or with bytes none reads, cannot raise here.
    def utf8(text)
      text = text.to_s
      text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text = text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace) unless text.encoding == Encoding::UTF_8
      text.valid_encoding? ? text : text.scrub
    end
    private_class_method :utf8

    # One whole path, such as a backtrace frame's file, which may hold a colon or a space
    # anywhere: named as relativize names it, else by its base name, and a home folder as ~.
    def portable_file(path, root)
      path = path.to_s
      relative = relativize(path, root)
      return relative unless SafePath.absolute?(relative)

      return "~" if CLI::AppRoot.home_dirs.include?(relative.b.sub(%r{[/\\]+\z}n, ""))

      last_piece(relative)
    end

    # The last piece of a path, split on either separator. One right after a Users or
    # home folder is a person's name, so it reads ~.
    def last_piece(path)
      pieces = path.split(%r{[/\\]+}).reject(&:empty?)
      return path if pieces.empty?

      pieces.size > 1 && pieces[-2].match?(/\A#{HOME_WORD}\z/) ? "~" : pieces.last
    end
    private_class_method :last_piece

    # A path under a gem prefix keeps the gem and version, as relativize gives it.
    def gem_relative_text(text)
      prefixes = gem_roots.to_h { |gem_root| [ gem_root, "" ] }
      gem_checkouts.each { |dir, name| prefixes[dir] ||= "#{name}/" }
      return text if prefixes.empty?

      known = prefixes.keys.sort_by { |dir| -dir.length }.map { |dir| Regexp.escape(dir) }.join("|")
      text.gsub(%r{(?<![\w.:/~])(?:#{known})(?=[^\s'"`:,/])}) { |prefix| prefixes[prefix] }
    end
    private_class_method :gem_relative_text

    # Each path after a known root that is a file on this machine, by its base name: the
    # first file-name end on the line that exists, as a dotted folder (`v1.2 build/`) ends one too.
    # Walked by byte offset: a character offset into UTF-8 text is counted from its start each time.
    def existing_files_by_name(text, root)
      scanner = StringScanner.new(text, fixed_anchor: true)
      out = +""
      pos = 0
      while scanner.skip_until(root)
        found = scanner.matched
        start = scanner.pos - found.bytesize
        path = existing_path(scanner, start)
        out << text.byteslice(pos, start - pos) << (path ? File.basename(path) : found)
        pos = start + (path || found).bytesize
        scanner.pos = pos
      end
      out << text.byteslice(pos..)
    end
    private_class_method :existing_files_by_name

    # Walks the folders from the scanner's place one at a time, trying the file name each one
    # starts with, so every character after the root is read once.
    def existing_path(scanner, start)
      while scanner.pos - start < PATH_LIMIT
        name = scanner.match?(FILE_NAME)
        path = name && scanner.string.byteslice(start, scanner.pos + name - start)
        return path if path && file?(path)

        scanner.skip(SPACED_FOLDER) or return nil
      end
      nil
    end
    private_class_method :existing_path

    # A NUL byte names no file, and File.exist? raises on it.
    def file?(path)
      File.exist?(path)
    rescue ArgumentError
      false
    end
    private_class_method :file?

    # A file of the gem the app sits inside (an engine's test/dummy) is the
    # app's own source: "../../app/models/x.rb". Compared as real paths, since
    # Bundler and the autoloader can spell one directory two ways (/tmp, /private/tmp).
    def enclosing_relative(path, root)
      real_root, gem_dir = enclosing_gem(root)
      return nil unless gem_dir

      real = real_path(path)
      return nil unless real.start_with?("#{gem_dir}/")

      Pathname.new(real).relative_path_from(Pathname.new(real_root)).to_s
    end

    # Keyed by the root's real path, so a deploy link moved to the next release is a new key.
    ENCLOSING = Concurrent::Map.new
    private_constant :ENCLOSING

    # [real root, real dir of the loaded gem holding it, or nil].
    def enclosing_gem(root)
      return nil if root.empty?

      real_root = current_real_root(root)
      ENCLOSING.compute_if_absent(real_root) do
        dir = Gem.loaded_specs.each_value.filter_map { |spec|
          next if spec.default_gem?

          dir = real_path(spec.full_gem_path.to_s)
          dir if real_root.start_with?("#{dir}/")
        }.max_by(&:length)
        [ real_root, dir ].freeze
      end
    end

    # Read again each run: a long-running server outlives the link the root is reached through.
    def current_real_root(root)
      RunCache.fetch([ :portable_real_root, root ]) { real_path(root).freeze }
    end

    def real_path(path)
      File.realpath(path)
    rescue SystemCallError
      File.expand_path(path)
    end

    # Every prefix a gem can be unpacked under, trailing separator included so
    # a prefix cannot match a sibling directory that merely starts the same.
    def gem_roots
      @gem_roots ||= (Gem.path + [ Gem.default_dir ]).compact.uniq
        .map { |dir| File.join(dir, "gems") + File::SEPARATOR }
    end

    # The loaded gem whose folder holds `path`, the innermost where one sits inside another.
    def owning_gem(path)
      Gem.loaded_specs.values.select { |s| path.to_s.start_with?("#{s.full_gem_path}/") }.max_by { |s| s.full_gem_path.length }
    end

    # A file a loaded gem ships. A `path:` gem kept in the repo, or a gem the
    # app sits inside (an engine's dummy app), is the app's own source; a
    # bundle installed under the root (vendor/bundle, .bundle) is still the gems'.
    def gem_file?(path, root)
      path = path.to_s
      root = "#{root.to_s.chomp(File::SEPARATOR)}#{File::SEPARATOR}"
      Gem.loaded_specs.each_value.any? do |spec|
        dir = "#{spec.full_gem_path}#{File::SEPARATOR}"
        path.start_with?(dir) && !app_owned_gem?(spec, dir, root)
      end
    end

    def app_owned_gem?(spec, dir, root)
      return true if root.start_with?(dir)
      return false unless dir.start_with?(root) && defined?(Bundler::Source::Path)

      source = spec.respond_to?(:source) ? spec.source : nil
      source.is_a?(Bundler::Source::Path) && !source.is_a?(Bundler::Source::Git)
    end

    # A gem the Gemfile takes from path: or git: is never unpacked under a
    # gem root, so its own checkout is the only prefix that names it. Longest
    # first, because one checkout can sit inside another. Kept per set of
    # loaded gems: a gem activated later is a checkout too.
    def gem_checkouts
      specs = Gem.loaded_specs
      key = [ specs.object_id, specs.size ]
      return @gem_checkouts if @gem_checkouts_key == key

      @gem_checkouts = specs.each_value.filter_map { |spec|
        dir = spec.full_gem_path.to_s
        next if dir.empty? || gem_roots.any? { |gem_root| dir.start_with?(gem_root) }
        [ dir + File::SEPARATOR, spec.full_name ]
      }.sort_by { |dir, _name| -dir.length }
      @gem_checkouts_key = key
      @gem_checkouts
    rescue => e
      RailsAiContext.debug_fail(e, [], label: "PortablePath.gem_checkouts")
    end
  end
end
