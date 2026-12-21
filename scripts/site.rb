#!/usr/bin/env ruby
# frozen_string_literal: true

# The website: the files under site/, filled in from this repository and
# written to the one directory GitHub Pages serves.
#
# Nothing on the page is typed in twice. The answers it shows are recorded by
# running the gem's own binary against site/sample_app while the site builds,
# the tool list and the counts come from the registry and the introspector
# map, the install prompt is the one docs/PROMPTS.md recommends, and every
# page under docs/ is rendered with the same layout. A placeholder nothing
# fills, a heading a quoted block has lost, a tool the docs page files under
# no category, a docs page the navigation does not place, or a tool call that
# fails stops the build instead of shipping braces or a stale answer.
#
#   bundle exec ruby scripts/site.rb _site

require "cgi"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "pathname"
require "rbconfig"
require "uri"
require "yaml"

module Site
  ROOT = File.expand_path("..", __dir__)
  SOURCE = File.join(ROOT, "site")
  SAMPLE_APP = "site/sample_app"
  REPO = "https://github.com/crisnahine/rails-ai-context"
  SITE = "https://crisnahine.github.io/rails-ai-context"
  # Public by design: IndexNow reads it back from the site to prove the pages are ours.
  INDEXNOW_KEY = "5272fe4a95483563c52a0be32ef9c8f4"
  # Left in a build so a later one knows the directory is its own to replace; Pages serves no dot file.
  MARK = ".rails-ai-context-site"

  # The answers the page shows: one call each, against the sample app, in the static tier.
  CALLS = {
    "schema" => %w[schema --table users],
    "model_details" => %w[model_details --model Article],
    "controllers" => %w[controllers --controller admin/articles],
    "routes" => %w[routes],
    "trace" => %w[search_code --pattern publishable? --match_type trace],
    "test_info" => %w[test_info],
    "onboard" => %w[onboard]
  }.freeze

  # The docs pages in the order the navigation lists them, with the short name
  # it shows. A page under docs/ that is not placed here, or placed here and
  # gone, stops the build.
  DOC_NAV = {
    "index" => "Overview", "QUICKSTART" => "Quickstart", "PROMPTS" => "Copy-paste prompts", "SETUP" => "AI tool setup",
    "GUIDE" => "Complete guide", "TOOLS" => "Tools reference", "RECIPES" => "Recipes", "CLI" => "CLI reference",
    "STANDALONE" => "Standalone mode", "CONFIGURATION" => "Configuration", "CUSTOM_TOOLS" => "Custom tools",
    "ARCHITECTURE" => "Architecture", "INTROSPECTORS" => "Introspectors", "SECURITY" => "Security model",
    "COMPATIBILITY" => "Compatibility", "TROUBLESHOOTING" => "Troubleshooting", "FAQ" => "FAQ"
  }.freeze
  DOC_ORDER = DOC_NAV.keys.freeze
  # Rendered at their old URLs and left out of the navigation: the release
  # checklist is for maintainers.
  DOC_UNLISTED = %w[RELEASING].freeze
  # Folders under docs/ whose pages render unlisted too.
  DOC_DIRS = %w[adr agents].freeze
  # Maintainer notes: rendered, but left out of the sitemap and llms.txt.
  DOC_UNINDEXED = %r{\Adocs/(?:agents/|RELEASING\.md\z)}

  # The elements a rendered docs page may hold. Anything else is a placeholder that lost its backticks.
  HTML_ELEMENTS = %w[
    a abbr article aside b blockquote br code col colgroup dd del details div dl dt em figcaption figure
    h1 h2 h3 h4 h5 h6 hr i img input ins kbd li ol p picture pre section small source span strong sub summary
    sup table tbody td tfoot th thead tr u ul var
  ].freeze

  # The hero plate: a few sections of the model answer, kept as the tool
  # printed them. A key number marks the lines the caption explains, and a
  # count keeps that many of the list items under a heading.
  PLATE = [
    [ 1, /\A# /, 0 ],
    [ 2, /\A## Columns/, 2 ],
    [ 3, /\A## Associations/, 2 ],
    [ 4, /\A## Validations/, 2 ],
    [ 5, /\A## Scopes/, 2 ],
    [ 6, /\A_Next:/, 0 ]
  ].freeze

  MERMAID_LOADER = <<~HTML
    <script type="module">
      import mermaid from "https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs";
      const dark = document.documentElement.dataset.theme === "dark" || (!document.documentElement.dataset.theme && matchMedia("(prefers-color-scheme: dark)").matches);
      mermaid.initialize({ startOnLoad: false, theme: dark ? "dark" : "neutral" });
      for (const code of document.querySelectorAll("code.language-mermaid")) {
        const pre = document.createElement("pre");
        pre.className = "mermaid";
        pre.textContent = code.textContent;
        code.closest("pre").replaceWith(pre);
      }
      mermaid.run();
    </script>
  HTML

  module_function

  def escape(text)
    CGI.escapeHTML(text.to_s)
  end

  def read(file, root: ROOT)
    File.read(File.join(root, file))
  end

  # The fenced code blocks under the first heading spelled `heading`, up to the
  # next heading of its level or above, each with the info string it opened
  # with. A `#` line inside a fence is the block's, not a heading.
  def fenced_blocks(text, heading)
    blocks = []
    level = nil
    fence = nil
    block = nil
    text.each_line(chomp: true) do |line|
      if fence
        if line.strip.start_with?(fence) && line.strip.delete(fence[0]).empty?
          blocks << { lang: block[:lang], body: block[:body].join("\n") } if level
          fence = nil
        elsif level
          block[:body] << line
        end
      elsif (opened = line.match(/\A {0,3}(`{3,}|~{3,})(.*)\z/))
        fence = opened[1]
        block = { lang: opened[2].strip, body: [] }
      elsif (head = line.match(/\A(\#{1,6}) (.*)\z/))
        break if level && head[1].length <= level

        level = head[1].length if level.nil? && head[2].strip == heading
      end
    end
    blocks
  end

  # Every placeholder filled in one pass, so braces inside a quoted block stay
  # as they are: `{{name}}` from `values`, which is markup already, and
  # `{{block FILE "HEADING" N}}` as the Nth fenced block under that heading in
  # FILE, escaped. A placeholder nothing fills is refused.
  def fill(template, values, read)
    template.gsub(/\{\{block (\S+) "([^"]+)" (\d+)\}\}|\{\{(\w+)\}\}/) do
      file, heading, n, name = Regexp.last_match.captures
      if name
        values.fetch(name) { raise "the page asks for {{#{name}}}, which the build does not fill" }
      else
        block = fenced_blocks(read.call(file), heading)[n.to_i]
        raise "#{file} has no fenced block #{n} under the heading \"#{heading}\"" if block.nil?

        escape(block[:body])
      end
    end
  end

  # A tool answers a name it cannot find with exit status 0, so the text decides too.
  def refused?(text)
    first = text.lines.map(&:strip).find { |line| !line.empty? }.to_s
    first.match?(/\bnot found\b|\AError\b|\A\[UNAVAILABLE/i) || text.include?("_No definition found")
  end

  # Each answer the page shows, recorded by running the gem's own binary on the
  # sample app in the static tier, as it answers an app that cannot boot.
  def record_answers(root: ROOT, app: SAMPLE_APP, calls: CALLS)
    calls.to_h do |key, args|
      command = [ RbConfig.ruby, "-I", "lib", "exe/rails-ai-context", "--app-path", app, "tool", *args, "--no-boot" ]
      out, err, status = Open3.capture3({ "RAILS_AI_CONTEXT_NO_UPDATE_CHECK" => "1" }, *command, chdir: root)
      raise "#{command.join(' ')} failed with status #{status.exitstatus}:\n#{err}" unless status.success?
      raise "#{command.join(' ')} printed nothing" if out.strip.empty?
      raise "#{command.join(' ')} answered a refusal, which the page must not show:\n#{out.lines.first(3).join}" if refused?(out)

      [ key, { "command" => "rails-ai-context --app-path #{app} tool #{args.join(' ')} --no-boot", "text" => out.rstrip } ]
    end
  end

  def plate(answer)
    lines = answer.lines(chomp: true)
    rows = []
    PLATE.each do |key, pattern, keep|
      at = lines.index { |line| line.match?(pattern) }
      raise "the model answer has no line matching #{pattern.inspect}, which the plate's key explains" if at.nil?

      rows << [ key, lines[at] ]
      next if keep.zero?

      items = lines[(at + 1)..].take_while { |line| line.start_with?("- ") }
      raise "the model answer's #{lines[at]} section holds no list item, so the plate would show an empty heading" if items.empty?

      items.first(keep).each { |line| rows << [ nil, line ] }
      rows << [ nil, "... #{items.size - keep} more" ] if items.size > keep
    end
    rows.map do |key, text|
      mark = key ? "<i aria-hidden=\"true\">#{key}</i>" : ""
      dim = text.start_with?("...") ? " dim" : ""
      "<span class=\"row#{dim}\">#{mark}#{escape(text)}</span>"
    end.join
  end

  def load_gem
    $LOAD_PATH.unshift(File.join(ROOT, "lib")) unless $LOAD_PATH.include?(File.join(ROOT, "lib"))
    require "rails_ai_context"
  end

  # The tools by category, as docs/TOOLS.md files them, each with the summary
  # its guide row states. A tool the page files nowhere, or a filed name the
  # registry lacks, is refused.
  def tools(tools_doc)
    load_gem
    registry = RailsAiContext::Tools::BaseTool.registered_tools.to_h { |tool| [ tool.tool_name.to_s, tool ] }
    table = tools_doc[/^## Quick navigation\n+((?:\|.*\n)+)/, 1] or raise "docs/TOOLS.md has no Quick navigation table"
    filed = table.lines.drop(2).map do |line|
      cells = line.split("|").map(&:strip).reject(&:empty?)
      link = cells[0].to_s.match(/\A\[(.+)\]\(#.+\)\z/) or raise "docs/TOOLS.md's Quick navigation row is not a linked category: #{line.strip}"
      [ link[1], cells[1].scan(/`(\w+)`/).flatten.map { |name| "rails_#{name}" } ]
    end
    unknown = filed.flat_map(&:last) - registry.keys
    raise "docs/TOOLS.md files tools the registry does not have: #{unknown.join(', ')}" unless unknown.empty?

    unfiled = registry.keys - filed.flat_map(&:last)
    raise "docs/TOOLS.md files these tools under no category: #{unfiled.join(', ')}" unless unfiled.empty?

    filed.map do |label, names|
      [ label, names.map { |name| [ name, RailsAiContext::CLI::ToolRunner.short_name(name), registry[name].guide_row.summary ] } ]
    end
  end

  # A guide row's summary, written for the tools guide, carries a little markdown: bold and code.
  def summary_markup(summary)
    escape(summary).gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>').gsub(/`([^`]+)`/, '<code>\1</code>')
  end

  def tools_markup(tools_doc)
    tools(tools_doc).map do |label, rows|
      items = rows.map do |name, short, summary|
        "<li><a href=\"TOOLS.html##{escape(name)}\"><code>#{escape(short)}</code></a><span>#{summary_markup(summary)}</span></li>"
      end
      "<section class=\"tool-group\"><h3>#{escape(label)}</h3><ul>\n#{items.join("\n")}\n</ul></section>"
    end.join("\n")
  end

  def thousands(number)
    number.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
  end

  # The numbers the page states, each read from where the code keeps it.
  def counts
    load_gem
    map = RailsAiContext::Introspector::INTROSPECTOR_MAP
    {
      "tools" => RailsAiContext::Tools::BaseTool.registered_tools.size.to_s,
      "introspectors" => map.size.to_s,
      "staticIntrospectors" => map.values.count { |klass| klass.static_tier != RailsAiContext::Introspectors::StaticTier::RUNTIME_ONLY }.to_s,
      "standardPreset" => RailsAiContext::Configuration::PRESETS.fetch(:standard).size.to_s,
      "maxChars" => thousands(RailsAiContext::Configuration.new.max_tool_response_chars),
      "rootBudget" => thousands(RailsAiContext::Serializers::Budget::BYTES.fetch(:root)),
      "staticResources" => RailsAiContext::Resources::STATIC_RESOURCES.size.to_s,
      "resourceTemplates" => RailsAiContext::Resources.resource_templates.size.to_s,
      "ciPairs" => ci_pairs.to_s,
      "version" => RailsAiContext::VERSION
    }
  end

  # The legs the unit matrix runs, expanded by GitHub's rule: an exclude drops every leg that holds all its
  # keys, and an include that fits no leg without changing a matrix value runs as a leg of its own.
  def ci_pairs(root: ROOT)
    matrix = YAML.load_file(File.join(root, ".github", "workflows", "unit-matrix.yml")).dig("jobs", "test", "strategy", "matrix")
    axes = matrix.except("include", "exclude")
    legs = axes.empty? ? [] : axes.reduce([ {} ]) { |acc, (key, values)| acc.product(values).map { |leg, value| leg.merge(key => value) } }
    legs.reject! { |leg| matrix.fetch("exclude", []).any? { |rule| rule.all? { |key, value| leg[key] == value } } }
    alone = matrix.fetch("include", []).count do |rule|
      legs.none? { |leg| rule.all? { |key, value| !axes.key?(key) || leg[key] == value } }
    end
    legs.size + alone
  end

  # A heading's id as GitHub spells it, so a link written for the repository lands on the site too.
  def slug(text, seen)
    base = text.gsub(/<[^>]+>/, "").gsub(/&[a-z]+;|&#\d+;/, "").downcase.gsub(/[^\p{L}\p{N} _-]/, "").tr(" ", "-")
    n = seen[base]
    seen[base] = n + 1
    n.zero? ? base : "#{base}-#{n}"
  end

  # Rouge's plain formatter wraps nothing, and the one kramdown picks by default is deprecated.
  def code_formatter
    @code_formatter ||= Class.new(Rouge::Formatters::HTML) do
      def stream(tokens, &block)
        yield '<pre class="highlight"><code>'
        super
        yield "</code></pre>"
      end
    end
  end

  # With block HTML parsed, kramdown files <summary> as a block it never sees
  # closed and swallows the rest of the page into it; its content is a line of text.
  def load_markdown
    return if defined?(@markdown_loaded) && @markdown_loaded

    require "kramdown"
    require "kramdown-parser-gfm"
    require "rouge"
    Kramdown::Parser::Html::Constants::HTML_CONTENT_MODEL["summary"] = :span
    @markdown_loaded = true
  end

  def render_markdown(markdown)
    load_markdown
    # Kramdown's typography is off: a `--app-path` outside backticks would
    # come out with a dash no shell accepts.
    document = Kramdown::Document.new(
      markdown,
      input: "GFM", hard_wrap: false, auto_ids: false, parse_block_html: true,
      smart_quotes: %w[apos apos quot quot],
      typographic_symbols: { hellip: "...", mdash: "---", ndash: "--", laquo: "&lt;&lt;", raquo: "&gt;&gt;", laquo_space: "&lt;&lt; ", raquo_space: " &gt;&gt;" },
      syntax_highlighter: "rouge", syntax_highlighter_opts: { css_class: "highlight", formatter: code_formatter }
    )
    html = document.to_html
    # A placeholder written as <name> outside backticks reaches the page as a
    # tag the browser hides, and the sentence loses its word.
    unknown = html.scan(/<([A-Za-z][\w-]*)[\s>]/).flatten.map(&:downcase).uniq - HTML_ELEMENTS
    raise "the page would carry a tag browsers do not know, which hides its text: #{unknown.map { |tag| "<#{tag}>" }.join(', ')}; write it in backticks" unless unknown.empty?

    # GitHub splits a table cell at any pipe not written \|, even inside
    # backticks, so the docs escape it there; kramdown keeps the backslash.
    html = html.gsub(%r{<t([dh])([^>]*)>(.*?)</t\1>}m) do
      tag, attrs, cell = $1, $2, $3
      "<t#{tag}#{attrs}>#{cell.gsub(%r{<code>(.*?)</code>}m) { "<code>#{$1.gsub('\\|', '|')}</code>" }}</t#{tag}>"
    end
    seen = Hash.new(0)
    html = html.gsub(%r{<h([1-6])>(.*?)</h\1>}m) { "<h#{$1} id=\"#{slug($2, seen)}\">#{$2}</h#{$1}>" }
    html.gsub(%r{<blockquote>\s*<p>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*(?:<br />)?\s*}) do
      kind = $1.downcase
      "<blockquote class=\"alert alert-#{kind}\"><p><strong class=\"alert-title\">#{kind.capitalize}</strong>"
    end
  end

  # Every page the site renders from docs/: the listed ones first, in the
  # navigation's order, then the unlisted ones and the folders' pages.
  def doc_pages(root: ROOT)
    top = Dir[File.join(root, "docs", "*.md")].map { |path| File.basename(path, ".md") }
    missing = DOC_ORDER - top
    raise "docs/ has no page for #{missing.join(', ')}, which the navigation lists" unless missing.empty?

    unplaced = top - DOC_ORDER - DOC_UNLISTED
    raise "docs/#{unplaced.join('.md, docs/')}.md is neither placed in the navigation (Site::DOC_NAV) nor left out of it (Site::DOC_UNLISTED)" unless unplaced.empty?

    folders = DOC_DIRS.flat_map { |dir| Dir[File.join(root, "docs", dir, "*.md")].sort.map { |path| Pathname(path).relative_path_from(Pathname(root)).to_s } }
    ((DOC_ORDER + DOC_UNLISTED).map { |name| "docs/#{name}.md" } + folders).map { |source| page_for(source, root) }
  end

  def page_for(source, root)
    text = read(source, root: root).sub(/\A---\n.*?\n---\n/m, "")
    title = text[/^# (.+)$/, 1].to_s.gsub(/[`*]/, "").strip
    out = source == "docs/index.md" ? "docs.html" : source.delete_prefix("docs/").sub(/\.md\z/, ".html")
    { source: source, out: out, title: title.empty? ? File.basename(source, ".md") : title, text: text }
  end

  # A relative link in a doc, as the site serves it: another doc becomes its
  # page, and anything else points into the repository at the built commit,
  # the file itself for an image and the page around it for a link.
  def rewrite_links(html, pages, from:, commit:)
    here = Pathname(from[:out]).dirname
    html.gsub(/\b(href|src)="([^"]+)"/) do
      attr, target = Regexp.last_match.captures
      next "#{attr}=\"#{target}\"" if target.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|#|//)})

      path, anchor = target.split("#", 2)
      resolved = (Pathname(from[:source]).dirname + CGI.unescapeHTML(path)).cleanpath.to_s
      page = pages.find { |candidate| candidate[:source] == resolved }
      url = if page
        Pathname(page[:out]).relative_path_from(here).to_s
      else
        "#{REPO}/#{attr == 'src' ? 'raw' : 'blob'}/#{commit}/#{resolved}"
      end
      "#{attr}=\"#{url}#{anchor ? "##{anchor}" : ''}\""
    end
  end

  # No doc links every decision record, and search engines need a link to find
  # a page when they have not read the sitemap.
  def decision_index(pages)
    items = pages.select { |page| page[:source].start_with?("docs/adr/") }.map do |page|
      "<li><a href=\"#{escape(page[:out])}\">#{escape(page[:title])}</a></li>"
    end
    "<h2 id=\"decision-records\">Decision records</h2>\n<ul>\n#{items.join("\n")}\n</ul>\n"
  end

  def render_doc(page, pages, template, values, root: ROOT, commit:)
    text = page[:text]
    content = rewrite_links(render_markdown(text), pages, from: page, commit: commit)
    content += decision_index(pages) if page[:source] == "docs/ARCHITECTURE.md"
    prefix = Pathname(".").relative_path_from(Pathname(page[:out]).dirname).to_s
    prefix = prefix == "." ? "" : "#{prefix}/"
    nav = DOC_NAV.map do |name, label|
      entry = pages.find { |candidate| candidate[:source] == "docs/#{name}.md" }
      current = entry == page ? ' aria-current="page"' : ""
      "<li><a href=\"#{prefix}#{entry[:out]}\"#{current}>#{escape(label)}</a></li>"
    end.join("\n")
    fill(template, values.merge(
      "title" => escape(page[:title]),
      "pageTitle" => escape(page_title(page[:title])),
      "description" => escape(description(page) || "#{page[:title]}: rails-ai-context documentation."),
      "pageUrl" => "#{SITE}/#{page[:out]}",
      "robots" => page[:source].match?(DOC_UNINDEXED) ? %(<meta name="robots" content="noindex">\n) : "",
      "content" => content,
      "docsNav" => nav,
      "mermaid" => content.include?('class="language-mermaid"') ? MERMAID_LOADER : "",
      "root" => prefix,
      "source" => escape(page[:source]),
      "sourceUrl" => "#{REPO}/blob/#{commit}/#{page[:source]}"
    ), ->(file) { read(file, root: root) })
  end

  def clip(text, limit)
    text.length <= limit ? text : "#{text[0, limit - 3].sub(/\s+\S*\z/, '')}..."
  end

  # Search results cut a title at about 60 characters, so a long one drops the site's name first.
  def page_title(title)
    return clip(title, 60) if title.include?("rails-ai-context")

    full = "#{title} · rails-ai-context"
    full.length <= 60 ? full : clip(title, 60)
  end

  # A page's first line set wholly in bold, or else its first paragraph of prose.
  def description(page)
    bold = page[:text].lines.map(&:strip).find { |text| text.match?(/\A\*\*.+\*\*\z/) }
    return bold.delete("*") if bold

    prose = page[:text].split(/\n{2,}/).map(&:strip).find { |block| block.match?(/\A[[:alpha:]`]/) && !block.start_with?("Status:") }
    prose && clip(prose.gsub(/\[([^\]]+)\]\([^)]*\)/, '\1').delete("`*").gsub(/\s+/, " "), 155)
  end

  # The day a file's content last changed. A shallow clone dates every file to
  # its one commit, and search engines stop trusting a lastmod that is wrong.
  def last_modified(file, root: ROOT)
    shallow, status = Open3.capture2("git", "-C", root, "rev-parse", "--is-shallow-repository")
    return nil unless status.success? && shallow.strip == "false"

    date, status = Open3.capture2("git", "-C", root, "log", "-1", "--format=%cs", "--", file)
    date.strip if status.success? && !date.strip.empty?
  end

  def sitemap(pages, root: ROOT)
    entries = [ "  <url><loc>#{escape(SITE)}/</loc></url>" ] + pages.map do |page|
      lastmod = last_modified(page[:source], root: root)
      "  <url><loc>#{escape("#{SITE}/#{page[:out]}")}</loc>#{"<lastmod>#{lastmod}</lastmod>" if lastmod}</url>"
    end
    %(<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n#{entries.join("\n")}\n</urlset>\n)
  end

  # The index https://llmstxt.org describes: what the gem is, then every docs page with the line it opens with.
  def llms_txt(pages, values)
    link = lambda do |page|
      line = "- [#{page[:title].gsub(/[\[\]]/) { |bracket| "\\#{bracket}" }}](#{SITE}/#{page[:out]})"
      description(page) ? "#{line}: #{description(page)}" : line
    end
    listed, unlisted = pages.partition { |page| page[:source].count("/") == 1 }
    <<~TEXT
      # rails-ai-context

      > A Ruby gem that lets AI coding agents (Claude Code, Cursor, GitHub Copilot, OpenCode, Codex CLI) ask a Rails app about itself: #{values['tools']} read-only tools answer from the schema, models, routes, controllers and views, over MCP or the command line, and still answer when the app cannot boot. Version #{values['version']}, MIT licensed.

      Install without a Gemfile change: `gem install rails-ai-context`, then `rails-ai-context init --tools claude --defaults` in the app's folder (`--tools` takes claude, cursor, copilot, opencode, codex or all). Source: #{REPO}

      ## Docs

      #{listed.map(&link).join("\n")}

      ## Optional

      #{unlisted.map(&link).join("\n")}
    TEXT
  end

  # Write the site to `out`: the landing page filled in, each docs page
  # rendered, the other files of site/ as they are, and the brand assets the
  # pages name. `out` must be new or a directory this wrote before, since it is
  # emptied first. Returns the files written, relative to `out`.
  def build(out:, answers:, commit:, root: ROOT)
    if File.exist?(out)
      raise "#{out} is there and was not written by this script, so it is left alone: give a new directory" unless File.exist?(File.join(out, MARK))

      FileUtils.rm_rf(out)
    end
    reader = ->(file) { read(file, root: root) }
    values = counts.merge("siteUrl" => SITE, "commit" => escape(commit), "commitShort" => escape(commit[0, 7]), "repo" => REPO,
                          "sampleApp" => "#{REPO}/tree/#{commit}/#{SAMPLE_APP}")
    answers.each do |key, answer|
      values["answer_#{key}"] = escape(answer["text"])
      values["command_#{key}"] = escape(answer["command"])
    end
    missing = CALLS.keys - answers.keys
    raise "no answer recorded for #{missing.join(', ')}" unless missing.empty?

    values["plate"] = plate(answers.fetch("model_details")["text"])
    values["toolList"] = tools_markup(reader.call("docs/TOOLS.md"))

    FileUtils.mkdir_p(out)
    File.write(File.join(out, MARK), "")
    File.write(File.join(out, ".nojekyll"), "")
    written = [ "index.html" ]
    File.write(File.join(out, "index.html"), fill(reader.call("site/index.html"), values, reader))

    pages = doc_pages(root: root)
    template = reader.call("site/docs.html")
    pages.each do |page|
      FileUtils.mkdir_p(File.join(out, File.dirname(page[:out])))
      File.write(File.join(out, page[:out]), render_doc(page, pages, template, values, root: root, commit: commit))
      written << page[:out]
    end
    indexed = pages.reject { |page| page[:source].match?(DOC_UNINDEXED) }
    File.write(File.join(out, "sitemap.xml"), sitemap(indexed, root: root))
    File.write(File.join(out, "llms.txt"), llms_txt(indexed, values))
    File.write(File.join(out, "#{INDEXNOW_KEY}.txt"), INDEXNOW_KEY)
    written.push("sitemap.xml", "llms.txt", "#{INDEXNOW_KEY}.txt")

    # The page's own files: the stylesheet, the script, and nothing a build
    # left behind (a dot file, the sample app, the two templates).
    Dir.children(File.join(root, "site")).sort.each do |name|
      path = File.join(root, "site", name)
      next if name.start_with?(".") || %w[index.html docs.html].include?(name) || !File.file?(path)

      FileUtils.cp(path, File.join(out, name))
      written << name
    end
    %w[icon.svg logo-light.svg logo-dark.svg social-preview.png].each do |name|
      FileUtils.cp(File.join(root, "docs", "assets", name), File.join(out, name))
      written << name
    end
    written
  end

  def live_page(url)
    uri = URI(url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 10, max_retries: 0) { |http| http.get(uri.request_uri) }
    response.body if response.is_a?(Net::HTTPOK)
  rescue StandardError
    nil
  end

  # The URLs this build adds, changes or removes, which is what IndexNow asks
  # for. Every page names the commit it was built from, which is no change, and
  # a page that cannot be read counts as changed.
  # shortcut: the live copy can be 10 minutes old, so a change undone that fast goes unsubmitted; the sitemap's lastmod still shows it.
  def changed_urls(out, live: method(:live_page))
    locations = ->(sitemap) { sitemap.to_s.scan(%r{<loc>([^<]+)</loc>}).flatten }
    content = lambda do |html|
      html = html.to_s.b
      commit = html[%r{/tree/(\h{40})}, 1]
      commit ? html.gsub(commit, "").gsub(commit[0, 7], "") : html
    end
    urls = locations.call(File.read(File.join(out, "sitemap.xml")))
    changed = urls.reject do |url|
      file = url.delete_prefix(SITE).delete_prefix("/")
      content.call(live.call(url)) == content.call(File.binread(File.join(out, file.empty? ? "index.html" : file)))
    end
    changed + (locations.call(live.call("#{SITE}/sitemap.xml")) - urls)
  end

  def indexnow_payload(urls)
    JSON.generate(host: URI(SITE).host, key: INDEXNOW_KEY, keyLocation: "#{SITE}/#{INDEXNOW_KEY}.txt", urlList: urls)
  end
end

if $PROGRAM_NAME == __FILE__
  usage = "usage: bundle exec ruby scripts/site.rb <out>\n       bundle exec ruby scripts/site.rb indexnow <out>"
  # Run before the deploy, while the live pages are still the old ones.
  if ARGV.first == "indexnow"
    # Without its directory it would build the site into ./indexnow.
    if ARGV.size != 2
      warn usage
      exit 2
    end
    urls = Site.changed_urls(File.expand_path(ARGV[1]))
    puts Site.indexnow_payload(urls) unless urls.empty?
    exit 0
  end
  if ARGV.size != 1
    warn usage
    exit 2
  end
  begin
    commit, status = Open3.capture2("git", "-C", Site::ROOT, "rev-parse", "HEAD")
    raise "git rev-parse HEAD failed, so the page cannot say what it was built from" unless status.success? && commit.strip.match?(/\A\h{40}\z/)

    commit = commit.strip
    answers = Site.record_answers
    out = File.expand_path(ARGV[0])
    written = Site.build(out: out, answers: answers, commit: commit)
    puts "wrote the site to #{out}: #{written.size} files at #{commit[0, 7]}, #{answers.size} answers recorded from #{Site::SAMPLE_APP}"
  rescue StandardError => e
    warn "site: #{e.message}"
    exit 1
  end
end
