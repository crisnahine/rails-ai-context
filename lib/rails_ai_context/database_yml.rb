# frozen_string_literal: true

require "uri"
require "yaml"

module RailsAiContext
  # config/database.yml read without booting: YAML, so anchors, merge keys and
  # comments follow the file format itself, and ERB never runs.
  module DatabaseYml
    ERB_SENTINEL = "__rails_ai_context_erb__"
    # `ENV["X"].presence || "mysql2"`: the literal is what runs with the variable unset.
    ERB_DEFAULT = /\|\|\s*(["'])([\w.-]+)\1\s*\z/
    # Tokens that open and close a block whose values neutralize_erb cannot pick a branch for.
    # A modifier `if` lexes as KEYWORD_IF_MODIFIER and `while x do` as KEYWORD_DO_LOOP, so neither counts.
    BLOCK_OPENERS = %i[KEYWORD_IF KEYWORD_UNLESS KEYWORD_WHILE KEYWORD_UNTIL KEYWORD_CASE KEYWORD_FOR
                       KEYWORD_BEGIN KEYWORD_DO KEYWORD_DO_BLOCK KEYWORD_DO_LAMBDA KEYWORD_DEF KEYWORD_CLASS KEYWORD_MODULE
                       LAMBDA_BEGIN].freeze
    BLOCK_CLOSERS = %i[KEYWORD_END BRACE_RIGHT].freeze
    NOT_CODE = %i[COMMENT NEWLINE EOF].freeze
    # `key: value` with a plain or quoted value; an alias, an anchor or a block scalar is left as written.
    BLOCK_VALUE = /^([ \t]*(?:-[ \t]+)?[^\s#:-][^:\n]*:[ \t]+)(?![*&|>#])\S.*$/
    # ActiveRecord.protocol_adapters' defaults.
    URL_SCHEME_ADAPTERS = { "postgres" => "postgresql", "mysql" => "mysql2", "sqlite" => "sqlite3" }.freeze

    module_function

    # The running environment's entry, or nil when the file is missing or unreadable.
    def env(root)
      data = file(root)
      data[RailsAiContext.environment_name] if data
    end

    # Every environment by name. Every database question routes here, so a run reads the file once.
    def file(root)
      RailsAiContext::RunCache.fetch([ :database_yml, root.to_s ]) { read_file(root) }
    end

    def read_file(root)
      path = File.join(root.to_s, "config/database.yml")
      return nil unless File.exist?(path)

      content = RailsAiContext::SafeFile.read(path)
      return nil unless content

      data = YAML.safe_load(neutralize_erb(content), aliases: true, permitted_classes: [ Symbol ])
      data if data.is_a?(Hash)
    rescue => e
      RailsAiContext.debug_fail(e, nil, label: "database_yml")
    end

    # Each database by name, in the file's order. An env whose values are all Hashes names one database per key.
    def databases(root)
      databases_in(env(root))
    end

    def databases_in(config)
      # An environment whose whole value is a URL is its one database.
      return { "primary" => { "url" => config } } if config.is_a?(String) && !config.empty?
      return {} unless config.is_a?(Hash) && config.any?

      config.values.all?(Hash) ? config : { "primary" => config }
    end

    # ActiveRecord::Base connects to an environment's first database, whatever it is called.
    def primary_name(root)
      primary_name_in(databases(root))
    end

    def primary_name_in(found)
      found.keys.first
    end

    # The primary database's settings.
    def primary(root)
      databases(root)[primary_name(root)]
    end

    # A database's schema_search_path as PostgreSQL reads it: an unquoted name folds to
    # lowercase and "$user" is the configured username. Unset, PostgreSQL's "$user", public.
    # namespace.c recomputeNamespacePath keeps a repeated schema's first place only.
    def schema_search_path(root, name = primary_name(root) || "primary")
      search_path_entries(root, name).map(&:first).uniq
    end

    # The schema only the search path's "$user" names, or nil: one the path also names outright is configured.
    def user_schema(root, name = primary_name(root) || "primary")
      entries = search_path_entries(root, name)
      user = entries.find(&:last)&.first
      user unless entries.any? { |schema, from_user| !from_user && schema == user }
    end

    # [schema, from_user] per search path entry.
    def search_path_entries(root, name)
      settings = entry(root, name)
      settings = {} unless settings.is_a?(Hash)
      known = adapter(name, settings).first
      return [ [ "public", false ] ] if known && !DatabaseFamily.of(known).postgresql?

      settings = settings.merge(url_settings(name, settings["url"]))
      # postgresql_adapter.rb:984 (8.1), :865 (7.0): schema_order is the older name.
      text = (settings["schema_search_path"] || settings["schema_order"]).to_s
      text = '"$user", public' if text.strip.empty?
      user = settings["username"].to_s
      SqlScan.new(text, family: :postgresql).split(",").filter_map do |part|
        next if part.empty? || computed?(part)

        schema = part.start_with?('"') ? SqlScan.names(part).first : part.downcase
        next unless schema

        next ([ user, true ] unless user.empty? || computed?(user)) if schema == "$user"

        [ schema, false ]
      end
    end

    # The named database's settings in the running environment, or nil.
    def entry(root, name)
      entry_in(databases(root), name)
    end

    def entry_in(found, name)
      found[name] || (found[primary_name_in(found)] if name == "primary")
    end

    # Rails' DatabaseConfigurations: an entry's own url wins over its keys, and an entry
    # without one takes <NAME>_DATABASE_URL, or DATABASE_URL for the primary.
    def url_adapter(name, own_url)
      url = url_for(name, own_url) or return nil

      scheme = url[/\A([a-z][a-z0-9+.-]*):/i, 1]&.tr("-", "_")
      scheme && URL_SCHEME_ADAPTERS.fetch(scheme, scheme)
    end

    def url_for(name, own_url)
      url = own_url.nil? ? ENV["#{name.upcase}_DATABASE_URL"] || (ENV["DATABASE_URL"] if name == "primary") : own_url.to_s
      url unless url.to_s.empty? || computed?(url)
    end

    # The username and schema_search_path a database URL carries, which Rails merges over the entry's keys.
    def url_settings(name, own_url)
      uri = URI.parse(url_for(name, own_url).to_s)
      found = uri.query ? URI.decode_www_form(uri.query).to_h.slice("schema_search_path") : {}
      found["username"] = URI.decode_www_form_component(uri.user) if uri.user
      found
    rescue URI::Error, ArgumentError
      {}
    end

    # [adapter, from_default]: the URL's scheme wins, then the entry's adapter. An ERB-computed
    # value is unknown unless it is one tag carrying its own literal default.
    def adapter(name, entry)
      entry = {} unless entry.is_a?(Hash)
      from_url = url_adapter(name.to_s, entry["url"])
      return [ from_url, false ] if from_url

      text = entry["adapter"]&.to_s
      return [ text, false ] unless computed?(text)
      return [ nil, false ] unless text.start_with?(ERB_SENTINEL) && text.scan(ERB_SENTINEL).size == 1

      literal = text.delete_prefix(ERB_SENTINEL)
      literal.empty? ? [ nil, false ] : [ literal, true ]
    end

    # An output tag becomes an unknown marker, other tags go, and both keep their
    # newlines so the rest of the file parses at its written indentation. A value
    # inside a block (`<% if %>`, `<% each do %>`), or on a line a code tag cuts into,
    # is unknown too: every branch stays in the text, and the one YAML keeps need not be the one that runs.
    def neutralize_erb(content)
      depth = 0
      last = 0
      line = 0
      cut_lines = []
      out = +""
      content.scan(RailsAiContext::ErbSource::TAG) do
        match = Regexp.last_match
        text = in_block(content[last...match.begin(0)], depth)
        out << text
        line += text.count("\n")
        tag, code = match[0], match[1].to_s
        if tag.start_with?("<%=")
          out << ERB_SENTINEL + erb_default(code).to_s
        elsif !RailsAiContext::ErbSource.comment?(code)
          change, runs = block_change(code)
          cut_lines << line if runs && out[((out.rindex("\n") || -1) + 1)..].match?(/\S/)
          depth = [ depth + change, 0 ].max
        end
        out << ("\n" * tag.count("\n"))
        line += tag.count("\n")
        last = match.end(0)
      end
      out << in_block(content[last..], depth)
      return out if cut_lines.empty?

      lines = out.lines
      cut_lines.each { |index| lines[index] = in_block(lines[index], 1) }
      lines.join
    end

    # [net blocks the code opens, whether it holds code at all], from Prism's tokens.
    def block_change(code)
      cut = AstCache.nesting_cut(code)
      tokens = Prism.lex(cut ? code.byteslice(0, cut) : code, version: AstCache::NEWEST_GRAMMAR).value.map { |token, _| token.type }
      # prism 2 splits BRACE_LEFT into _HASH and _ARGUMENT kinds.
      opened = tokens.count { |type| BLOCK_OPENERS.include?(type) || type.start_with?("BRACE_LEFT") }
      # Text past a nesting cut goes unread, so its block counts as left open.
      [ opened - tokens.count { |type| BLOCK_CLOSERS.include?(type) } + (cut ? 1 : 0), tokens.any? { |type| !NOT_CODE.include?(type) } ]
    end

    def in_block(text, depth)
      depth.positive? ? text.gsub(BLOCK_VALUE) { "#{Regexp.last_match(1)}#{ERB_SENTINEL}" } : text
    end

    def erb_default(code)
      code[ERB_DEFAULT, 2] || env_fetch_default(code)
    end

    # `ENV.fetch("X", "mysql2")` or `ENV.fetch("X") { "mysql2" }`: the literal is what runs with the variable unset.
    def env_fetch_default(code)
      statements = AstCache.parse_string(code).value.statements.body
      default = Introspectors::EnvReferences.fetch_default(statements.first) if statements.size == 1
      default.unescaped if default.is_a?(Prism::StringNode) && default.unescaped.match?(/\A[\w.-]+\z/)
    end

    def computed?(value)
      value.to_s.include?(ERB_SENTINEL)
    end
  end
end
