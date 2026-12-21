# frozen_string_literal: true

require "spec_helper"
require "socket"
require "tmpdir"
require "yaml"

load File.expand_path("../scripts/site.rb", __dir__)

# The website is filled in from the repository, so these hold the page to what
# the repository states: the install prompt, the tool registry, the docs pages
# and their links, and the answers recorded against the sample app.
RSpec.describe "the website build" do
  root = File.expand_path("..", __dir__)
  template = File.read(File.join(root, "site", "index.html"))
  commit = "0123456789abcdef0123456789abcdef01234567"
  # The floor gemfiles carry the gem's own dependencies alone, so the examples that render docs skip there.
  no_markdown = begin
    %w[kramdown kramdown-parser-gfm rouge].each { |name| require name }
    false
  rescue LoadError => e
    "the site group is not in this bundle (#{e.message})"
  end

  # Stands in for a recorded run: the shape the tools print, short.
  answers = Site::CALLS.to_h do |key, args|
    text = key == "model_details" ? File.read(File.join(root, "spec", "fixtures", "site", "model_details.md")) : "# #{key}\n\n- one\n\n_[STATIC] stand-in_"
    [ key, { "command" => "rails-ai-context tool #{args.join(' ')}", "text" => text } ]
  end

  def scratch
    dir = Dir.mktmpdir("rails-ai-context-site-")
    yield File.join(dir, "site")
  ensure
    FileUtils.rm_rf(dir)
  end

  it "reads a fenced block under its own heading, and a hash line inside one is the block's" do
    text = [
      "# Top", "", "```markdown", "## A", "```", "",
      "## A", "", "```text", "one", "# not a heading", "```", "", "### Deeper", "", "~~~diff", "+two", "~~~", "",
      "## B", "", "````", "three", "```", "````"
    ].join("\n")

    expect(Site.fenced_blocks(text, "A")).to eq([ { lang: "text", body: "one\n# not a heading" }, { lang: "diff", body: "+two" } ])
    expect(Site.fenced_blocks(text, "B")).to eq([ { lang: "", body: "three\n```" } ])
    expect(Site.fenced_blocks(text, "Missing")).to eq([])
  end

  it "refuses a placeholder nothing fills, and leaves braces a quoted block holds" do
    read = ->(_file) { "## H\n\n```\n{{kept}} <tag>\n```\n" }

    expect { Site.fill("{{nope}}", {}, read) }.to raise_error(RuntimeError, /\{\{nope\}\}/)
    expect { Site.fill('{{block X.md "H" 2}}', {}, read) }.to raise_error(RuntimeError, /no fenced block 2/)
    expect(Site.fill('<code>{{block X.md "H" 0}}</code> {{a}}', { "a" => "b" }, read)).to eq("<code>{{kept}} &lt;tag&gt;</code> b")
  end

  it "quotes the install prompt the docs recommend, so the page and the README cannot drift from it" do
    expect(template).to include('{{block docs/PROMPTS.md "Install (recommended)" 0}}')
    expect(Site.fenced_blocks(File.read(File.join(root, "docs", "PROMPTS.md")), "Install (recommended)")).not_to be_empty
  end

  it "lists every registered tool once, under the category the tools reference files it in" do
    groups = Site.tools(File.read(File.join(root, "docs", "TOOLS.md")))
    names = groups.flat_map { |_, rows| rows.map(&:first) }

    expect(names.sort).to eq(RailsAiContext::Tools::BaseTool.registered_tools.map(&:tool_name).map(&:to_s).sort)
    expect(names.uniq.size).to eq(names.size)
    expect(groups.flat_map { |_, rows| rows.map(&:last) }).to all(match(/\S/))
  end

  it "refuses a tools reference that files a tool the registry lacks, or leaves one unfiled" do
    doc = File.read(File.join(root, "docs", "TOOLS.md"))

    expect { Site.tools(doc.sub("`search_code`", "`search_code`, `fly`")) }.to raise_error(RuntimeError, /rails_fly/)
    expect { Site.tools(doc.sub("`search_code`, ", "")) }.to raise_error(RuntimeError, /under no category: rails_search_code/)
  end

  it "counts what the registry, the introspector map and the configuration hold" do
    counts = Site.counts

    expect(counts["tools"]).to eq(RailsAiContext::Tools::BaseTool.registered_tools.size.to_s)
    expect(counts["introspectors"]).to eq(RailsAiContext::Introspector::INTROSPECTOR_MAP.size.to_s)
    expect(counts["staticIntrospectors"].to_i).to be_between(1, counts["introspectors"].to_i - 1)
    expect(counts["standardPreset"]).to eq(RailsAiContext::Configuration::PRESETS[:standard].size.to_s)
    expect(counts["maxChars"]).to match(/\A\d{1,3}(,\d{3})*\z/)
    expect(counts["maxChars"].delete(",").to_i).to eq(RailsAiContext::Configuration.new.max_tool_response_chars)
    expect(counts["rootBudget"].delete(",").to_i).to eq(RailsAiContext::Serializers::Budget::BYTES[:root])
    expect(counts["version"]).to eq(RailsAiContext::VERSION)
    expect(counts["staticResources"]).to eq(RailsAiContext::Resources::STATIC_RESOURCES.size.to_s)
    expect(counts["resourceTemplates"]).to eq(RailsAiContext::Resources.resource_templates.size.to_s)
  end

  it "fills the landing page's counts from the code and the unit matrix" do
    expect(Site.counts["ciPairs"]).to eq(Site.ci_pairs.to_s)
    expect(template).to include("{{ciPairs}} Ruby and Rails pairs", "{{resourceTemplates}} resource templates", "{{staticResources}} static resources")
    expect(template).not_to match(/\b\d+ Ruby and Rails pairs/)
  end

  it "counts the unit matrix legs the way GitHub expands the matrix" do
    legs = lambda do |matrix|
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".github", "workflows"))
        File.write(File.join(dir, ".github", "workflows", "unit-matrix.yml"), YAML.dump("jobs" => { "test" => { "strategy" => { "matrix" => matrix } } }))
        Site.ci_pairs(root: dir)
      end
    end
    rubies = %w[3.2 3.3]
    rails = %w[7.0 7.1 8.0]

    expect(legs.call("ruby" => rubies, "rails" => rails)).to eq(6)
    # An exclude that matches no leg removes nothing, and one key alone removes every leg it matches.
    expect(legs.call("ruby" => rubies, "rails" => rails, "exclude" => [ { "ruby" => "3.1", "rails" => "8.0" } ])).to eq(6)
    expect(legs.call("ruby" => rubies, "rails" => rails, "exclude" => [ { "rails" => "7.0" } ])).to eq(4)
    # An include that only adds a key widens the legs it fits, and one that fits none is a leg of its own.
    expect(legs.call("ruby" => rubies, "rails" => rails, "include" => [ { "ruby" => "3.3", "experimental" => true } ])).to eq(6)
    expect(legs.call("ruby" => rubies, "rails" => rails, "include" => [ { "ruby" => "3.1", "rails" => "7.0" } ])).to eq(7)
  end

  it "states in the README the counts the code holds" do
    readme = File.read(File.join(root, "README.md"))
    counts = Site.counts
    pairs = Site.ci_pairs

    expect(readme).to include("#{counts['introspectors']} introspectors", "#{counts['staticIntrospectors']} of the #{counts['introspectors']} introspectors")
    expect(readme).to include("`:full` runs all #{counts['introspectors']} and `:standard` runs #{counts['standardPreset']}")
    expect(readme).to include("#{pairs} Ruby and Rails pairs", "`max_tool_response_chars`, #{counts['maxChars']}", "#{counts['rootBudget']} bytes")
    expect(readme.scan(/\b(\d+) introspectors\b/).flatten.uniq).to eq([ counts["introspectors"] ])
  end

  # The MCP registry listing and the gem's page are published from these files, and the release only rewrites their versions.
  it "states in server.json and the gemspec the tool count the registry holds" do
    description = JSON.parse(File.read(File.join(root, "server.json")))["description"]
    gemspec = File.read(File.join(root, "rails-ai-context.gemspec"))
    tools = Site.counts["tools"]

    expect(description.scan(/\b(\d+) MCP tools\b/).flatten).to eq([ tools ])
    expect(gemspec.scan(/\b(\d+) (?:live )?tools\b/).flatten.uniq).to eq([ tools ])
  end

  # The README's FAQ card is a picture, so a question or answer changed in docs/FAQ.md would stay on it unnoticed.
  it "puts on the README's FAQ card only the FAQ's questions and its first question's answer, the same in both themes" do
    readme = File.read(File.join(root, "README.md"))
    section = nil
    faq = File.read(File.join(root, "docs", "FAQ.md")).split(/^(?=##+ )/).each_with_object({}) do |block, found|
      heading, body = block.split("\n", 2)
      section = heading.delete_prefix("## ").delete_suffix("...") if heading.start_with?("## ")
      next unless heading.start_with?("### ")

      question = heading.delete_prefix("### ")
      question = "#{section} #{question.delete_prefix('...')}" if question.start_with?("...")
      found[question] = body.to_s.delete("*")
    end
    cards = %w[light dark].map do |theme|
      svg = File.read(File.join(root, "docs", "assets", "faq-#{theme}.svg"))
      %w[q a].to_h { |kind| [ kind, svg.scan(%r{<text class="#{kind}"[^>]*>(.*?)</text>}).flatten.map { |text| CGI.unescapeHTML(text.gsub(/<[^>]+>/, "")) } ] }
    end
    featured, *others = cards.first["q"]

    expect(cards.last).to eq(cards.first)
    expect(others).not_to be_empty
    expect(faq.keys).to include(featured, *others)
    expect(cards.first["a"]).not_to be_empty
    cards.first["a"].each { |line| expect(faq[featured]).to include(line), "the FAQ's answer to #{featured} holds no: #{line}" }
    expect(readme).to include(%(<a href="#{Site::SITE}/FAQ.html"><picture>), featured, *others)
  end

  it "draws the plate from the model answer's own lines, with a key number on each kind of fact" do
    plate = Site.plate(answers.fetch("model_details")["text"])
    rows = plate.scan(%r{<span class="row[^"]*">(?:<i aria-hidden="true">\d+</i>)?(.*?)</span>}).flatten.map { |row| CGI.unescapeHTML(row) }

    expect(plate.scan(%r{<i aria-hidden="true">(\d+)</i>}).flatten).to eq(%w[1 2 3 4 5 6])
    expect(rows.reject { |row| row.start_with?("...") }).to all(satisfy { |row| answers["model_details"]["text"].include?(row) })
    expect(rows).to include(a_string_starting_with("... "))
  end

  it "refuses a model answer that lost a section the plate's key explains, or whose section is empty" do
    text = answers.fetch("model_details")["text"]

    expect { Site.plate(text.sub("## Scopes", "## Named scopes")) }.to raise_error(RuntimeError, /no line matching/)
    expect { Site.plate(text.sub(/## Scopes\n(- .*\n)+/, "## Scopes\n\n")) }.to raise_error(RuntimeError, /Scopes section holds no list item/)
  end

  it "spells a heading's id as GitHub does, so a link written for the repository lands" do
    seen = Hash.new(0)

    expect(Site.slug("Schema &amp; Models", seen)).to eq("schema--models")
    expect(Site.slug("<code>rails_get_schema</code>", seen)).to eq("rails_get_schema")
    expect(Site.slug("Install (recommended)", seen)).to eq("install-recommended")
    expect(Site.slug("Install (recommended)", seen)).to eq("install-recommended-1")
  end

  it "places every docs page in the navigation, and refuses one it does not place" do
    pages = Site.doc_pages
    tops = pages.first(Site::DOC_ORDER.size)

    expect(tops.map { |page| page[:source] }).to eq(Site::DOC_ORDER.map { |name| "docs/#{name}.md" })
    expect(tops.map { |page| page[:out] }).to include("docs.html", "TOOLS.html")
    expect(pages.map { |page| page[:out] }).to include("RELEASING.html", a_string_starting_with("adr/"), a_string_starting_with("agents/"))
    expect(tops.map { |page| page[:title] }).to all(match(/\S/))
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "docs"))
      Site::DOC_ORDER.each { |name| File.write(File.join(dir, "docs", "#{name}.md"), "# #{name}\n") }
      File.write(File.join(dir, "docs", "NEW.md"), "# New\n")
      expect { Site.doc_pages(root: dir) }.to raise_error(RuntimeError, /docs\/NEW\.md is neither placed/)
    end
  end

  it "rewrites a doc's links: another doc becomes its page, a file in the repository points at the built commit" do
    pages = [ { source: "docs/CLI.md", out: "CLI.html" }, { source: "docs/TOOLS.md", out: "TOOLS.html" }, { source: "docs/adr/0001-x.md", out: "adr/0001-x.html" } ]
    html = '<a href="TOOLS.md#rails_query">a</a> <a href="adr/0001-x.md">b</a> <a href="../README.md">c</a> <a href="#here">d</a> <a href="https://example.com/x.md">e</a> <img src="assets/x.png">'
    from_adr = '<a href="../CLI.md">f</a>'

    expect(Site.rewrite_links(html, pages, from: pages[0], commit: commit)).to eq(
      "<a href=\"TOOLS.html#rails_query\">a</a> <a href=\"adr/0001-x.html\">b</a> <a href=\"#{Site::REPO}/blob/#{commit}/README.md\">c</a> <a href=\"#here\">d</a> <a href=\"https://example.com/x.md\">e</a> <img src=\"#{Site::REPO}/raw/#{commit}/docs/assets/x.png\">"
    )
    expect(Site.rewrite_links(from_adr, pages, from: pages[2], commit: commit)).to eq('<a href="../CLI.html">f</a>')
  end

  it "renders GitHub's markdown: tables, fenced code, alerts and heading ids", skip: no_markdown do
    html = Site.render_markdown("# T\n\n> [!NOTE]\n> Mind this.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```ruby\nputs 1\n```\n")

    expect(html).to include('<h1 id="t">T</h1>', '<blockquote class="alert alert-note"><p><strong class="alert-title">Note</strong>', "<table>", 'class="language-ruby highlighter-rouge"')
  end

  it "keeps a flag's dashes and straight quotes, which kramdown would otherwise set as typography", skip: no_markdown do
    expect(Site.render_markdown(%(Run --prune with "x" and 'y'... done\n))).to include(%(Run --prune with "x" and 'y'... done))
  end

  it "renders a details block whose summary kramdown would otherwise swallow the page into", skip: no_markdown do
    html = Site.render_markdown("<details>\n<summary class=\"x\">Example <b>output</b></summary>\n\n| a |\n|---|\n| 1 |\n\n</details>\n\nAfter `<summary>`.\n")

    expect(html).to include('<summary class="x">Example <b>output</b></summary>', "<table>", "</details>", "<p>After <code>&lt;summary&gt;</code>.</p>")
    expect(html).not_to include("&lt;/summary&gt;", "&lt;/details&gt;")
  end

  it "shows a pipe escaped for GitHub inside a table cell's code as a bare pipe", skip: no_markdown do
    html = Site.render_markdown("| a | b |\n|---|---|\n| x | `GET\\|POST` and `a \\|\\|= b` |\n\nOutside a table `a\\|b` stays.\n")

    expect(html).to include("<code>GET|POST</code>", "<code>a ||= b</code>", "<code>a\\|b</code>")
    expect(html).not_to include("GET\\|POST")
  end

  it "has no unescaped pipe in a code span of a docs table, which GitHub would split the cell at" do
    rows = Dir[File.expand_path("../docs/**/*.md", __dir__)].flat_map do |path|
      File.readlines(path).each_with_index.filter_map do |line, i|
        next unless line.start_with?("|")

        "#{File.basename(path)}:#{i + 1}" if line.scan(/(`+)(.+?)\1/).any? { |_, code| code.match?(/(?<!\\)\|/) }
      end
    end

    expect(rows).to eq([])
  end

  it "refuses a placeholder written as a tag outside backticks, which a browser would hide", skip: no_markdown do
    expect { Site.render_markdown("The <name> database stopped.\n") }.to raise_error(RuntimeError, /<name>.*backticks/)
    expect(Site.render_markdown("The `<name>` database stopped.\n")).to include("<code>&lt;name&gt;</code>")
  end

  it "builds the page filled in, every docs page, and every local file the pages name", skip: no_markdown do
    scratch do |out|
      written = Site.build(out: out, answers: answers, commit: commit)
      page = File.read(File.join(out, "index.html"))
      local = Dir[File.join(out, "**", "*.html")].flat_map do |file|
        html = File.read(file)
        expect(html).not_to match(/\{\{/), file
        html.scan(/\b(?:href|src)="([^"#:]+)(?:#[^"]*)?"/).flatten.map { |rel| File.expand_path(rel, File.dirname(file)) }
      end

      expect(written).to include("index.html", "docs.html", "TOOLS.html", "style.css", "main.mjs", "icon.svg", "social-preview.png")
      expect(page).to include(commit, RailsAiContext::VERSION, '<a href="TOOLS.html#rails_get_schema"><code>schema</code></a>')
      expect(page).to include(CGI.escapeHTML(answers["routes"]["text"]))
      expect(local.uniq).to all(satisfy { |path| File.exist?(path) })
      expect(File.exist?(File.join(out, "sample_app"))).to be(false)
      expect(File.read(File.join(out, "TOOLS.html"))).to include('id="rails_get_schema"')
      expect(File.read(File.join(out, "TOOLS.html"))).to include(%(<link rel="canonical" href="#{Site::SITE}/TOOLS.html">))

      # Search engines and AI assistants get every public page, and none of the maintainer notes.
      sitemap = File.read(File.join(out, "sitemap.xml"))
      llms = File.read(File.join(out, "llms.txt"))
      expect(written).to include("sitemap.xml", "llms.txt")
      expect(sitemap).to include("<loc>#{Site::SITE}/</loc>", "<loc>#{Site::SITE}/TOOLS.html</loc>", "/adr/0001-")
      expect(llms).to include("[Quickstart](#{Site::SITE}/QUICKSTART.html): ", "#{RailsAiContext::Tools::BaseTool.registered_tools.size} read-only tools")
      expect(sitemap + llms).not_to match(%r{/agents/|RELEASING})
      expect(File.read(File.join(out, "RELEASING.html"))).to include('<meta name="robots" content="noindex">')
      expect(File.read(File.join(out, "TOOLS.html"))).not_to include("noindex")
      expect(JSON.parse(page[%r{<script type="application/ld\+json">(.*?)</script>}m, 1])).to include("version" => RailsAiContext::VERSION)

      # A second build replaces the first, which it wrote.
      Site.build(out: out, answers: answers.merge("routes" => { "command" => "x", "text" => "second" }), commit: commit)
      expect(File.read(File.join(out, "index.html"))).to include("second")
    end
  end

  it "dates a page by its source file's last commit, and not at all from a shallow clone" do
    Dir.mktmpdir("rails-ai-context-site-") do |dir|
      repo = File.join(dir, "repo")
      git = ->(*args, cwd: repo) { system({ "GIT_COMMITTER_DATE" => "2026-03-04T05:06:07Z" }, "git", "-C", cwd, "-c", "user.name=t", "-c", "user.email=t@example.com", *args, out: File::NULL, err: File::NULL) or raise "git #{args.first} failed" }
      FileUtils.mkdir_p(repo)
      git.call("init")
      File.write(File.join(repo, "page.md"), "# Page\n")
      git.call("add", ".")
      git.call("commit", "-m", "page")

      expect(Site.last_modified("page.md", root: repo)).to eq("2026-03-04")
      expect(Site.last_modified("never-committed.md", root: repo)).to be_nil

      git.call("clone", "--depth", "1", "file://#{repo}", File.join(dir, "shallow"), cwd: dir)
      expect(Site.last_modified("page.md", root: File.join(dir, "shallow"))).to be_nil
    end
  end

  it "names the pages that differ from the live site, ignoring the commit each one was built from", skip: no_markdown do
    scratch do |out|
      expect(Site).to receive(:sitemap).with(anything, root: root).and_call_original
      Site.build(out: out, answers: answers, commit: commit, root: root)
      tools = "#{Site::SITE}/TOOLS.html"
      live = lambda do |url|
        file = url == "#{Site::SITE}/" ? "index.html" : url.delete_prefix("#{Site::SITE}/")
        File.binread(File.join(out, file)).gsub(commit, "f" * 40).gsub(commit[0, 7], "f" * 7)
      end

      expect(Site.changed_urls(out, live: live)).to eq([])
      expect(Site.changed_urls(out, live: ->(url) { url == tools ? "older" : live.call(url) })).to eq([ tools ])
      expect(Site.changed_urls(out, live: ->(url) { url == tools ? nil : live.call(url) })).to eq([ tools ])
      expect(Site.changed_urls(out, live: ->(url) { url == tools ? "#{live.call(url)}4194304" : live.call(url) })).to eq([ tools ])

      gone = "#{Site::SITE}/GONE.html"
      expect(Site.changed_urls(out, live: ->(url) { url.end_with?("sitemap.xml") ? "#{live.call(url)}<loc>#{gone}</loc>" : live.call(url) })).to eq([ gone ])
    end
  end

  it "reads a live page only when it answers 200, and treats a failure as no page" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    thread = Thread.new do
      2.times do
        client = server.accept
        path = client.gets.split[1]
        loop { break if client.gets.to_s.strip.empty? }
        body = path == "/ok" ? "the page" : "missing"
        client.write("HTTP/1.1 #{path == '/ok' ? '200 OK' : '404 Not Found'}\r\nContent-Length: #{body.size}\r\nConnection: close\r\n\r\n#{body}")
        client.close
      end
    end

    expect(Site.live_page("http://127.0.0.1:#{port}/ok")).to eq("the page")
    expect(Site.live_page("http://127.0.0.1:#{port}/gone")).to be_nil
    thread.join
    server.close
    expect(Site.live_page("http://127.0.0.1:#{port}/ok")).to be_nil
  end

  it "puts each page's date in the sitemap, read from the root the site is built from" do
    allow(Site).to receive(:last_modified).with("docs/TOOLS.md", root: "/some/root").and_return("2026-01-02")
    allow(Site).to receive(:last_modified).with("docs/NEW.md", root: "/some/root").and_return(nil)
    sitemap = Site.sitemap([ { source: "docs/TOOLS.md", out: "TOOLS.html" }, { source: "docs/NEW.md", out: "NEW.html" } ], root: "/some/root")

    expect(sitemap).to include("<loc>#{Site::SITE}/TOOLS.html</loc><lastmod>2026-01-02</lastmod>", "<loc>#{Site::SITE}/NEW.html</loc></url>")
  end

  it "fails the indexnow command when there is no build to compare, so the workflow can warn" do
    Dir.mktmpdir do |dir|
      out, err, status = Open3.capture3(RbConfig.ruby, File.join(root, "scripts", "site.rb"), "indexnow", dir)

      expect(status.success?).to be(false)
      expect(out).to eq("")
      expect(err).to include("sitemap.xml")
    end
  end

  it "refuses the indexnow command without its directory instead of building the site into ./indexnow" do
    Dir.mktmpdir do |dir|
      out, err, status = Open3.capture3(RbConfig.ruby, File.join(root, "scripts", "site.rb"), "indexnow", chdir: dir)

      expect(status.exitstatus).to eq(2)
      expect(out).to eq("")
      expect(err).to include("site.rb indexnow <out>")
      expect(Dir.children(dir)).to be_empty
    end
  end

  it "hands IndexNow a key the site serves, scoped to the site's own path", skip: no_markdown do
    scratch do |out|
      Site.build(out: out, answers: answers, commit: commit)
      payload = JSON.parse(Site.indexnow_payload([ "#{Site::SITE}/TOOLS.html" ]))

      expect(payload).to include("host" => "crisnahine.github.io", "key" => Site::INDEXNOW_KEY, "urlList" => [ "#{Site::SITE}/TOOLS.html" ])
      expect(payload["keyLocation"]).to start_with("#{Site::SITE}/")
      expect(File.read(File.join(out, File.basename(payload["keyLocation"])))).to eq(Site::INDEXNOW_KEY)
      expect(Site::INDEXNOW_KEY).to match(/\A[a-zA-Z0-9-]{8,128}\z/)
    end
  end

  it "links every sitemap page from the landing page, so a crawler finds them without the sitemap", skip: no_markdown do
    scratch do |out|
      Site.build(out: out, answers: answers, commit: commit)
      reached = [ "index.html" ]
      reached.each do |page|
        File.read(File.join(out, page)).scan(/href="([^"#:]+\.html)(?:#[^"]*)?"/).flatten.each do |link|
          target = Pathname(File.dirname(page)).join(link).cleanpath.to_s
          reached << target if File.exist?(File.join(out, target)) && !reached.include?(target)
        end
      end
      listed = File.read(File.join(out, "sitemap.xml")).scan(%r{<loc>#{Regexp.escape(Site::SITE)}/([^<]*)</loc>}).flatten.map { |page| page.empty? ? "index.html" : page }

      expect(listed - reached).to eq([])
    end
  end

  it "gives a page a title search results won't cut, without the site's name twice" do
    expect(Site.page_title("FAQ")).to eq("FAQ · rails-ai-context")
    expect(Site.page_title("rails-ai-context documentation")).to eq("rails-ai-context documentation")

    long = Site.page_title("Derive Prism listener registration ourselves, not via prism's register_public_methods")
    expect(long).to eq("Derive Prism listener registration ourselves, not via...")
    expect(long.length).to be <= 60
  end

  it "describes a page by its bold line, or else its first paragraph of prose" do
    expect(Site.description({ text: "# T\n\n**The line.**\n\nProse.\n" })).to eq("The line.")
    expect(Site.description({ text: "# T\n\nStatus: accepted\n\nThe `first` [part](a.md) of\nit.\n\nMore.\n" })).to eq("The first part of it.")
    expect(Site.description({ text: "# T\n\n#{'word ' * 60}\n" }).length).to be <= 155
    expect(Site.description({ text: "# T\n\n- a list\n" })).to be_nil
  end

  it "holds every indexed docs page to a title and a description search results can show", skip: no_markdown do
    scratch do |out|
      Site.build(out: out, answers: answers, commit: commit)
      pages = File.read(File.join(out, "sitemap.xml")).scan(%r{<loc>#{Regexp.escape(Site::SITE)}/([^<]+)</loc>}).flatten
      lengths = pages.to_h do |page|
        html = File.read(File.join(out, page))
        [ page, [ CGI.unescapeHTML(html[%r{<title>(.*?)</title>}, 1]).length, CGI.unescapeHTML(html[/name="description" content="([^"]*)"/, 1]).length ] ]
      end

      expect(lengths.reject { |_, (title, description)| title <= 60 && description.between?(50, 160) }).to eq({})
    end
  end

  it "leaves alone a directory it did not write" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "keep.txt"), "mine")

      expect { Site.build(out: dir, answers: answers, commit: commit) }.to raise_error(RuntimeError, /was not written by this script/)
      expect(File.read(File.join(dir, "keep.txt"))).to eq("mine")
    end
  end

  it "refuses to build without every answer the page shows" do
    scratch do |out|
      expect { Site.build(out: out, answers: answers.except("routes"), commit: commit) }.to raise_error(RuntimeError, /no answer recorded for routes/)
    end
  end

  it "loads no script or style from another origin on the landing page" do
    foreign = template.scan(/<(?:script|link)\b[^>]*\b(?:src|href)="(https?:[^"]+)"/).flatten
      .reject { |url| url.start_with?("https://crisnahine.github.io/rails-ai-context/") }

    expect(foreign).to eq([])
  end

  # Rouge's token classes are left out: which of them a page has depends on the code its docs hold.
  it "styles only classes a built page, the build or the page script puts on an element", skip: no_markdown do
    scratch do |out|
      Site.build(out: out, answers: answers, commit: commit)
      css = File.read(File.join(root, "site", "style.css")).gsub(%r{/\*.*?\*/}m, "")
      selectors = css.scan(/([^{}]+)\{/).flatten.flat_map { |list| list.split(",") }.map(&:strip)
        .reject { |selector| selector.start_with?("@") || selector.start_with?(".highlight ") }
      styled = selectors.flat_map { |selector| selector.scan(/\.(-?[_a-zA-Z][\w-]*)/).flatten }.uniq
      pages = Dir[File.join(out, "**", "*.html")].map { |file| File.read(file) }.join
      script = File.read(File.join(root, "site", "main.mjs")) + File.read(File.join(root, "scripts", "site.rb"))
      present = pages.scan(/class="([^"]*)"/).flatten.flat_map(&:split) +
        script.scan(/class(?:List\.\w+\(|Name = )"([\w-]+)"/).flatten

      expect(styled - present).to eq([])
    end
  end

  it "records an answer by running the gem's own binary on the sample app" do
    recorded = Site.record_answers(calls: Site::CALLS.slice("schema", "trace"))

    expect(recorded.keys).to eq(%w[schema trace])
    expect(recorded["schema"]["command"]).to eq("rails-ai-context --app-path site/sample_app tool schema --table users --no-boot")
    expect(recorded["schema"]["text"]).to include("## Table: users", "[STATIC]")
    expect(recorded["trace"]["text"]).to include("app/services/article_publisher.rb")
  end

  it "refuses an answer the binary could not give, and one that names nothing the app has" do
    expect { Site.record_answers(calls: { "x" => %w[no_such_tool] }) }.to raise_error(RuntimeError, /failed with status/)
    expect { Site.record_answers(calls: { "x" => %w[controllers --controller admin/nope] }) }.to raise_error(RuntimeError, /answered a refusal.*not found/m)
    expect(Site.refused?("# Trace: `x`\n\n_No definition found for `def x`_\n")).to be(true)
    expect(Site.refused?("[UNAVAILABLE: requires a booted Rails app]")).to be(true)
    expect(Site.refused?("## Table: users\n")).to be(false)
  end

  # The README's "A closer look" quotes the gem's own answers, trimmed, and its
  # first table quotes one line each. A line the gem no longer prints fails here.
  it "quotes in the README only lines the gem prints for the sample app" do
    require "shellwords"
    readme = File.read(File.join(root, "README.md"))
    closer = readme[/^## A closer look\n(.*?)^## The tools/m, 1]
    blocks = Site.fenced_blocks("## X\n\n#{closer}", "X").map { |block| block[:body].lines(chomp: true) }
    commands = blocks.filter_map { |lines| lines.first[/\A\$ rails-ai-context --app-path site\/sample_app tool (.+?) --no-boot\z/, 1] }
    calls = commands.each_with_index.to_h { |args, i| [ "readme#{i}", Shellwords.split(args) ] }
    calls.merge!("user" => %w[model_details --model User], "articles" => %w[controllers --controller articles], "tests" => %w[test_info], "routes" => %w[routes])
    recorded = Site.record_answers(calls: calls).values.map { |answer| answer["text"] }
    quoted = blocks.flat_map { |lines| lines.drop(lines.first.start_with?("$ ") ? 1 : 0) }.reject(&:empty?)
    table = readme[/^\| When \| What the assistant gets \| A real line from an answer \|\n\|.*?\n((?:\|.*\n)+)/, 1]
    cells = table.lines.map { |row| row.split(" | ").last.delete_suffix(" |\n").strip }

    expect(commands.size).to be >= 4
    expect(cells.size).to be >= 6
    (quoted + cells.flat_map { |cell| cell.split(" · ") }).each do |line|
      expect(recorded.any? { |text| text.include?(line) }).to be(true), "the gem prints no line holding: #{line}"
    end
  end
end
