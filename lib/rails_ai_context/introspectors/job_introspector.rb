# frozen_string_literal: true

require "set"
require "yaml"

module RailsAiContext
  module Introspectors
    # Discovers ActiveJob jobs, mailers, Action Cable channels, and the
    # Sidekiq workers that are none of those: a class that includes
    # Sidekiq::Job or Sidekiq::Worker is not an ActiveJob descendant and does
    # not live in app/jobs/, so both job passes miss it. On an app that runs
    # its background work that way, workers are the whole picture.
    class JobIntrospector < Base
      extend StaticTier
      static_tier :alternate_source

      CHANNEL_MACROS = %i[identified_by stream_from stream_for periodically].freeze

      # Both kinds of job live in all three; which one a class is comes from
      # the class, never from the directory.
      JOB_DIRS = %w[app/jobs app/workers app/sidekiq].freeze
      ACTIVE_JOB_BASES = %w[ActiveJob::Base ApplicationJob ActionMailer::MailDeliveryJob].freeze
      QUE_JOB_BASES = %w[Que::Job].freeze
      JOB_CALLBACKS = %i[
        before_enqueue after_enqueue around_enqueue before_perform after_perform around_perform after_discard
      ].freeze
      JOB_MACROS = (%i[
        queue_as queue_with_priority enqueue_after_transaction_commit= limits_concurrency include
        sidekiq_throttle step queue_name_prefix=
      ] + RetryPolicy::MACROS + JOB_CALLBACKS).freeze

      # @return [Hash] async workers, mailers, and channels
      def call
        jobs = merge_with_source(extract_jobs, extract_jobs_from_source)

        {
          jobs: jobs,
          workers: extract_workers,
          job_bases: job_bases,
          enqueue_helpers: enqueue_helpers,
          async_methods: async_methods,
          mailers: booted_mailers[:mailers],
          mailer_bases: booted_mailers[:bases],
          channels: extract_channels,
          connections: extract_connections,
          recurring_jobs: recurring_jobs,
          sidekiq_config: extract_sidekiq_config,
          solid_queue_config: extract_solid_queue_config,
          mailer_settings: mailer_settings(booted_mailers[:mailers], booted: true)
        }
      end

      # Mailers and channels are ordinary classes in ordinary directories, so
      # the answer is the same with or without a booted app. Only the way in
      # differs: descendants when Rails is up, the AST when it is not.
      def static_call
        {
          jobs: extract_jobs_from_source,
          workers: extract_workers,
          job_bases: job_bases,
          enqueue_helpers: enqueue_helpers,
          async_methods: async_methods,
          mailers: source_mailers[:mailers],
          mailer_bases: source_mailers[:bases],
          channels: extract_channels_from_source,
          connections: extract_connections,
          recurring_jobs: recurring_jobs,
          sidekiq_config: extract_sidekiq_config,
          solid_queue_config: extract_solid_queue_config,
          mailer_settings: mailer_settings(source_mailers[:mailers])
        }
      end

      private

      def extract_jobs
        return [] unless defined?(ActiveJob::Base)

        JOB_DIRS.each { |kind| EagerLoad.dir(app.root, kind: kind) }

        ActiveJob::Base.descendants.filter_map do |job|
          next if job.name.nil? || job.name == "ApplicationJob" || DeclaredConstant.renamed?(job) ||
                  job.name.start_with?("ActionMailer", "ActiveStorage::", "ActionMailbox::", "Turbo::", "Sentry::")
          next unless app_defined?(job)
          if SuperclassChain.abstract_base?(job.name, inherited: DeclaredConstant.carried(job.descendants).any?) || abstract_job?(job.name)
            reflected_bases << { name: job.name, file: source_file_for(job), active_job: true }
            next
          end

          queue = job.queue_name
          # The default is a lambda; another Proc is a queue_as block, and a
          # Proc argument is stored as its inspect string, with the line that set it.
          if queue.equal?(ActiveJob::Base.queue_name)
            queue = job.queue_name_from_part(nil)
          elsif queue.is_a?(Proc)
            queue = labelled(COMPUTED_QUEUE, queue.source_location && block_at(*queue.source_location))
          elsif queue.to_s.include?("#<Proc:")
            location = queue.match(/#<Proc:0x\h+ (.+):(\d+)(?: \(lambda\))?>/)
            queue = labelled(PROC_QUEUE, location && proc_at(location[1], location[2].to_i))
          end

          {
            name: job.name,
            file: source_file_for(job),
            active_job: true,
            queue: queue.to_s,
            # A block priority is a Proc here; the source names it instead.
            priority: (job.priority unless job.priority.is_a?(Proc))
          }.compact
        end.sort_by { |j| j[:name] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_jobs")
      end

      # The bases the listings leave out, each with the file it was read from, so a base
      # asked for by name is answered from its source.
      def job_bases
        from_source = job_candidates.filter_map { |name, candidate| base_record(name, candidate) if base?(name) }
        known = from_source.map { |base| base[:name] }
        (from_source + reflected_bases.reject { |base| known.include?(base[:name]) }).sort_by { |base| base[:name] }
      end

      # What a base declares is what every job inheriting it runs with, such as the queue
      # all its workers use.
      def base_record(name, candidate)
        declares = candidate_body(name).select { |m| JOB_BASE_DECLARATIONS.include?(m[:macro]) }
                         .sort_by { |m| m[:offset] }.map { |m| written(candidate.source, m) }
        heirs = job_candidates.keys.select { |other| other != name && chain_of(other).include?(name) }
        { name: name, file: candidate.file, active_job: (true if active_job?(name)), queue: inherited_queue(name),
          options: inherited_options(name).presence, retries: retries(name).presence,
          declares: declares.presence, inherited_by: heirs.sort.presence }.compact
      end

      # What a base declares beyond its queue, options and retries: the mixins, the
      # throttle and the callbacks every job below it runs with.
      JOB_BASE_DECLARATIONS = (%i[include sidekiq_throttle queue_with_priority enqueue_after_transaction_commit= limits_concurrency] +
                               JOB_CALLBACKS).freeze

      # Sidekiq hands `sidekiq_options` to a subclass and ActiveJob hands it `queue_as`,
      # so both are read down the app's chain, the nearest class that sets a key winning.
      def inherited_options(name)
        chain_of(name).reverse.reduce({}) { |options, link| options.merge(sidekiq_options(job_candidates[link].ast[:macros])) }
      end

      # Which class up the chain set each option this class did not set itself.
      def option_sources(name)
        chain_of(name).drop(1).each_with_object({}) do |link, sources|
          sidekiq_options(job_candidates[link].ast[:macros]).each_key do |key|
            sources[key] ||= link unless sidekiq_options(job_candidates[name].ast[:macros]).key?(key)
          end
        end
      end

      def inherited_queue(name)
        chain_of(name).each_with_index.lazy.filter_map { |link, depth| queue_as(job_candidates[link].ast, own: depth.zero?, prefix: class_prefix(name, depth)) }.first
      end

      # What the job's chain and its concerns declare, in the order Ruby runs it.
      def declared(name)
        @declared ||= {}
        @declared[name] ||= begin
          candidate = job_candidates[name]
          root = app.root.to_s
          # Each class on the chain is a candidate whose walk is already done.
          read = ->(_path, _source, constant) { (key = candidate_names[constant]) && job_candidates[key].ast }
          # The chain kind detection reads, so a job's kind and its chain never disagree.
          bases = chain_of(name).drop(1).map { |base| [ job_candidates[base].declared, File.join(root, job_candidates[base].file) ] }
          ClassDeclarations.for(candidate.declared, keys: %i[macros], listeners: CHAIN_LISTENERS, root: root, read: read,
                                                    source: candidate.source, file: File.join(root, candidate.file), cache: (@chain_walks ||= {}), bases: bases)
        end
      end

      # ActiveJob appends each class's handlers after its superclass's; Sidekiq's retry setting and
      # backoff are the nearest class's, so only the last of each is listed.
      def retry_hits(name)
        macros = Array(declared(name).declarations[:macros]).select { |m| RetryPolicy::MACROS.include?(m[:macro]) }
        setting = ->(m) { m[:macro] == :sidekiq_options ? (:sidekiq_retry if (m[:option_nodes] || {})[:retry]) : (m[:macro] if RetryPolicy::BLOCK_MACROS.include?(m[:macro])) }
        last = macros.each_with_index.to_h { |m, index| [ setting.call(m), index ] }
        macros.each_with_index.select { |m, index| (key = setting.call(m)).nil? || last[key] == index }.map(&:first)
      end

      def retries(name)
        RetryPolicy.entries(retry_hits(name))
      end

      # A listing row names a retry block and leaves its body to the job's page,
      # so the short form rides the record when it differs.
      def retry_fields(name)
        hits = retry_hits(name)
        entries = RetryPolicy.entries(hits)
        labels = RetryPolicy.labels(hits)
        { retries: entries.presence, retry_labels: (labels unless labels == entries) }.compact
      end

      # The `self.queue_name_prefix =` in effect where the class at `depth` of the chain first calls queue_as,
      # or at the end of the chain without one: `queue_as` reads the prefix when it runs. Nil when no class sets one.
      def class_prefix(name, depth = nil)
        found = declared(name)
        target = depth && found.chain[depth]&.name
        prefix = nil
        Array(found.declarations[:macros]).each do |m|
          return prefix if target && m[:macro] == :queue_as && (m[:declared_in] || found.chain.first.name) == target
          next unless m[:macro] == :queue_name_prefix=

          value = Array(m[:values]).first
          prefix = { text: value.to_s } if value.nil? || value.is_a?(String) || value.is_a?(Symbol)
        end
        prefix
      end

      def labelled(label, source)
        source ? "#{label}: `#{source}`" : label
      end

      def block_at(file, line)
        queue_as_walk(file)&.dig(:macros)&.find { |m| m[:macro] == :queue_as && m[:location] == line && m[:block] }&.dig(:block)
      end

      # Only one Proc literal on the line says which one it was.
      def proc_at(file, line)
        found = queue_as_walk(file)&.dig(:procs)&.select { |literal| literal[:line] == line } || []
        found.first[:source] if found.one?
      end

      # Only the app's own files are read; a job file reuses the walk that found it. Each class
      # of a file that declares several walked only its own body, so that file is walked whole.
      def queue_as_walk(file)
        @queue_as_walks ||= {}
        @queue_as_walks.fetch(file) do
          @queue_as_walks[file] = begin
            real = File.realpath(file)
            root = app.root.to_s
            if SourceScan.under_root?(file, real, root, app_root_real) && !PathResolver.linked_out?(file, root)
              relative = SourceScan.relative_file(file, real, root, app_root_real)
              walked = job_candidates.values.select { |candidate| candidate.file == relative }
              (walked.first.ast if walked.one?) ||
                (source = SafeFile.read(file)) && SourceIntrospector.walk_source(source, QUEUE_AS_LISTENERS)
            end
          rescue SystemCallError
            nil
          end
        end
      end

      # This class and its ancestors among the candidates, nearest first.
      def chain_of(name)
        return [] unless job_candidates.key?(name)

        chain = [ name ]
        while (parent = superclass_of(chain.last)) && !chain.include?(parent)
          chain << parent
        end
        chain
      end

      COMPUTED_QUEUE = "computed by a block"
      PROC_QUEUE = "queue_as given a Proc: ActiveJob does not call it, so the queue is named after the Proc's text"
      PROC_LITERAL = /\A(?:->|(?:lambda|proc|Proc\.new)(?![\w.]))/

      QUEUE_AS_LISTENERS = {
        macros: -> { Listeners::GenericMacroListener.new(*JOB_MACROS, block_source: [ :queue_as, :queue_with_priority, *RetryPolicy::BLOCK_SOURCE ],
                                                                     call_source: JOB_CALLBACKS, hook_receiver: true) },
        procs:  Listeners::ProcLiteralListener,
        queue_assignments: Listeners::QueueAssignmentListener
      }.freeze

      # The chain walk reads each class's macros and follows its concerns.
      CHAIN_LISTENERS = { macros: QUEUE_AS_LISTENERS[:macros], methods: Listeners::MethodsListener, mixins: Listeners::MixinsListener }.freeze

      # A literal queue by name; one picked at enqueue time by the source that
      # picks it, the way other computed values read.
      def queue_as(ast, own: true, prefix: nil)
        hit = ast[:macros].find { |m| m[:macro] == :queue_as } or return assigned_queue(ast, own)
        return queue_name_from_part(hit[:args].first.to_s, prefix) if hit[:args].any?
        return labelled(COMPUTED_QUEUE, hit[:block]) if hit[:block]

        source = hit[:values].first.to_s.gsub(/\s+/, " ").strip
        return COMPUTED_QUEUE if source.empty?

        assigned = Array(ast[:procs]).find { |literal| literal[:constant] == source }
        return labelled(PROC_QUEUE, assigned[:source]) if assigned

        Array(hit[:proc_lines]).any? ? labelled(PROC_QUEUE, source) : "`#{source}` (computed)"
      end

      # Resque reads @queue off the class itself, so a subclass does not inherit it, and
      # asks `def self.queue` only when @queue is unset; Que resolves self.queue up the superclass chain.
      def assigned_queue(ast, own)
        hits = Array(ast[:queue_assignments]).reverse
        hit = (own && hits.find { |a| a[:form] == :ivar }) || hits.find { |a| a[:form] != :ivar } or return nil
        hit[:queue] || "`#{hit[:source]}` (computed)"
      end

      # ActiveJob's queue_name_from_part, with the queue settings the app's config assigns and a
      # prefix the class sets itself over the config's. A setting the static tier cannot evaluate
      # reads as its source, with a note why.
      def queue_name_from_part(part, class_prefix = nil)
        settings = active_job_queue_settings
        name = part || settings.dig(:default_queue_name, :text) || "default"
        used = [ (settings[:default_queue_name] unless part) ]
        prefix = class_prefix || settings[:queue_name_prefix]
        if prefix && !prefix[:text].empty?
          delimiter = settings[:queue_name_delimiter]
          name = [ prefix[:text], name ].join(delimiter ? delimiter[:text] : "_")
          used.push(prefix, delimiter)
        end

        notes = used.compact.filter_map { |setting| setting[:note] }.uniq
        notes.empty? ? name : "#{name} (#{notes.join("; ")})"
      end

      QUEUE_SETTINGS = %i[queue_name_prefix queue_name_delimiter default_queue_name].freeze

      # config/application.rb, then this environment's file over it.
      def active_job_queue_settings
        @active_job_queue_settings ||= [ "config/application.rb", "config/environments/#{RailsAiContext.environment_name}.rb" ]
          .each_with_object({}) do |file, settings|
            config_assignments(file).each do |hit|
              path = hit[:path]
              next unless hit[:assignment] && path.size == 2 && path.first == :active_job && QUEUE_SETTINGS.include?(path.last)

              settings[path.last] = queue_setting(path.last, hit)
            end
          end
      end

      # Only a string or symbol written as one is the value Rails sees.
      def queue_setting(key, hit)
        literal = hit[:literal]
        text = literal ? hit[:value].to_s : "`#{hit[:source]}`"
        note = if hit[:condition] then "#{key} set only `#{hit[:condition]}`"
        elsif !literal then "computed"
        end
        { text: text, note: note }
      end

      def config_assignments(file)
        Array(config_walk(file)[:config])
      end

      CONFIG_FILE_LISTENERS = {
        config: Listeners::ConfigAssignmentListener,
        calls: -> { Listeners::MethodCallListener.new(names: REGISTER_CALLS.keys + %w[load_defaults]) },
        previews: -> { Listeners::PreviewPathsListener.new(framework: :action_mailer) }
      }.freeze

      # One walk of a config file per run, shared by the queue settings, the GoodJob cron and the mailer settings.
      def config_walk(relative)
        @config_file_walks ||= {}
        @config_file_walks.fetch(relative) do
          source = config_source(relative)
          @config_file_walks[relative] = source ? SourceIntrospector.walk_source(source, CONFIG_FILE_LISTENERS) : {}
        end
      end

      def config_source(relative)
        @config_sources ||= {}
        @config_sources.fetch(relative) { @config_sources[relative] = SafePath.read(relative, under: app.root.to_s).first }
      end

      def sidekiq_options(macros)
        hit = macros.find { |m| m[:macro] == :sidekiq_options }
        hit ? (hit[:option_values] || {}).transform_keys(&:to_s) : {}
      end

      # Named and subclassed like a base, and a job by its own chain: a subclassed class
      # that reaches neither ActiveJob nor a Sidekiq mixin is no job and no job base.
      # A class that leaves the work to its subclasses is a base too, whatever it is called.
      def base?(name)
        (worker?(name) || active_job?(name) || que_job?(name)) &&
          (SuperclassChain.abstract_base?(name, inherited: inherited_names.include?(name)) || abstract_job?(name))
      end

      # Marked abstract, or the entry it actually runs only raises: `perform`, and `execute` too when `perform` delegates
      # to it or is missing; `run` for a Que job. NotImplementedError makes a raise abstract alone, any other raise does
      # once a subclass exists.
      def abstract_job?(name)
        (@abstract_jobs ||= {}).fetch(name) do
          candidate = job_candidates[name]
          @abstract_jobs[name] = !candidate.nil? && (marked_abstract?(candidate.source) || runs_abstract_entry?(name))
        end
      end

      def runs_abstract_entry?(name)
        subclassed = inherited_names.include?(name)
        if !active_job?(name) && que_job?(name)
          run = nearest_entry(name, "run")
          return run.nil? ? false : only_raises?(run, subclassed)
        end

        perform = nearest_entry(name, "perform")
        return only_raises?(perform, subclassed) if perform && !calls_execute?(perform)

        execute = nearest_entry(name, "execute")
        return only_raises?(execute, subclassed) if execute && (perform.nil? || calls_execute?(perform))

        perform.nil? ? false : only_raises?(perform, subclassed)
      end

      # [the statements of the nearest instance method of that name up the chain], nil when none defines it.
      def nearest_entry(name, entry)
        chain_of(name).each do |link|
          candidate = job_candidates[link]
          found = ActionResolver.own_methods(candidate.ast[:methods], candidate.declared).find { |m| m[:name] == entry && m[:scope] == :instance }
          return entry_statements(candidate.source, found) if found
        end
        nil
      end

      def entry_statements(source, method)
        return [] unless method[:offset] && method[:end_offset]

        node = AstCache.parse_string(source.byteslice(method[:offset]...method[:end_offset]))&.value&.then { |tree| tree.statements.body.first }
        node.is_a?(Prism::DefNode) && node.body.is_a?(Prism::StatementsNode) ? node.body.body : []
      end

      def only_raises?(statements, subclassed)
        raised = statements.one? && statements.first
        return false unless raised.is_a?(Prism::CallNode) && raised.receiver.nil? && %i[raise fail].include?(raised.name)

        subclassed || raised.arguments&.arguments&.first&.slice.to_s.start_with?("NotImplementedError")
      end

      # `super` hands the work to the parent's perform, which is what calls execute.
      def calls_execute?(statements)
        statements.any? do |statement|
          AstWalk.each(statement).any? do |node|
            node.is_a?(Prism::SuperNode) || node.is_a?(Prism::ForwardingSuperNode) || (node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :execute)
          end
        end
      end

      # `self.abstract_class = true` (as ActiveRecord spells it) or `abstract!`.
      def marked_abstract?(source)
        tree = AstCache.parse_string(source)&.value or return false
        AstWalk.each(tree).any? do |node|
          next false unless node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

          node.name == :abstract! || (node.name == :abstract_class= && node.arguments&.arguments&.first.is_a?(Prism::TrueNode))
        end
      end

      def reflected_bases
        @reflected_bases ||= []
      end

      # delayed_job's handle_asynchronously wraps a model method so every call is
      # queued; the app has no job class for it at all. Called from a module, it
      # wraps the method on each model that includes the module.
      def async_methods
        found = []
        modules = {}
        sources = []
        model_sources(skip_concerns: false) do |record|
          sources << [ record.path, record.source ]
          next unless record.source.include?("handle_asynchronously")

          # app/models/concerns is an autoload root of its own.
          owner = DeclaredConstant.resolve(record.source, record.path_name.delete_prefix("Concerns::"))
          calls = async_calls(record)
          DeclaredConstant.declared_names(record.source, path_name: owner).include?(owner) ? found.concat(calls.map { |call| { owner: owner, **call } }) : modules[owner] = calls
        end
        found + mixin_async_methods(sources, modules)
      end

      # A concern that includes the concern runs its `included` block on its own includers, so
      # the walk follows each module includer until it reaches classes.
      def mixin_async_methods(sources, modules)
        return [] if modules.empty?

        mixins = sources.flat_map { |_path, source| DeclaredConstant.declared_module_names(source) }.to_set -
          sources.flat_map { |_path, source| DeclaredConstant.declared_names(source) }
        found = []
        seen = modules.keys.to_set
        until modules.empty?
          reached = Hash.new { |hash, key| hash[key] = [] }
          Includers.of(app.root, sources, modules.keys, macros: %i[include prepend]).each do |name, includers|
            includers.uniq.each do |includer|
              next reached[includer].concat(modules[name]) if mixins.include?(includer)

              found.concat(modules[name].map { |call| { owner: includer, **call } })
            end
          end
          modules = reached.reject { |name, _| seen.include?(name) }
          seen.merge(modules.keys)
        end
        found.uniq
      end

      def async_calls(record)
        walked = SourceIntrospector.walk_source(record.source, { calls: -> { Listeners::GenericMacroListener.new(:handle_asynchronously) } })
        walked[:calls].filter_map do |call|
          method = call[:args].first or next
          options = call[:option_values].map { |key, value| "#{key}: #{value}" }
          { method: method.to_s, file: "#{record.file}:#{call[:location]}", options: options.join(", ").presence }.compact
        end
      end

      ENQUEUE_HELPERS = %w[enqueue enqueue_in enqueue_at].freeze

      # An app that enqueues through its own helper (`Jobs.enqueue(:process_post)`) names a
      # job by a symbol; the helper's def says whose namespace it is and which argument.
      def enqueue_helpers
        methods = job_candidates.values.flat_map { |candidate| candidate.ast[:methods] }
        SourceScan.each(app.root, kind: "lib") do |record|
          methods.concat(ActionResolver.methods_in(record.source)) if record.source.include?("def self.enqueue")
        end
        methods.filter_map { |method|
          next unless method[:scope] == :class && ENQUEUE_HELPERS.include?(method[:name])

          owner = ActionResolver.owner_name(method).presence or next
          params = Array(method[:params]).map { |param| param[:name].to_s }
          { owner: owner, method: method[:name], job_arg: params.index { |name| name.match?(/job|klass|class/) } || 0 }
        }.uniq
      end

      # Reflection answers the queue; the source answers what reflection cannot
      # see: retries and signatures, and the Resque jobs, POROs and jobs in roots
      # Zeitwerk never loads. On a name both answer, reflection wins.
      def merge_with_source(reflected, from_source)
        return from_source if reflected.empty?

        sourced = from_source.to_h { |job| [ job[:name], job ] }
        merged = reflected.map { |job| (sourced.delete(job[:name]) || {}).except(:unknown_base).merge(job) }
        bases = reflected_bases.map { |base| base[:name] }
        (merged + sourced.values.reject { |job| bases.include?(job[:name]) }).sort_by { |job| job[:name] }
      end

      # `descendants` is every ActiveJob subclass in the process, and the name
      # prefixes above only cover the framework's own - a job from any other gem
      # was counted as the app's. Where the class is defined answers it for gems
      # the list has never heard of. A class with no source location stays:
      # dropping one would understate what the app runs.
      def app_defined?(klass)
        location = Object.const_source_location(klass.name)&.first
        return true unless location

        SourceScan.under_root?(location, File.realpath(location), app.root.to_s, app_root_real)
      rescue NameError, ArgumentError, TypeError, SystemCallError
        true
      end

      def app_root_real
        @app_root_real ||= File.realpath(app.root.to_s)
      rescue SystemCallError
        @app_root_real = app.root.to_s
      end

      def extract_jobs_from_source
        job_candidates.filter_map do |name, candidate|
          next if name == "ApplicationJob" || worker?(name) || base?(name)

          ast = candidate.ast
          active = active_job?(name)
          que = !active && que_job?(name)
          unknown_base = !active && !que
          next if unknown_base && !performs?(ActionResolver.own_methods(ast[:methods], candidate.declared))

          queue = inherited_queue(name) || (queue_name_from_part(nil, class_prefix(name)) if active)

          perform_method = ActionResolver.entry_point(ast[:methods], names: que ? ActionResolver::QUE_ENTRY_POINTS : ActionResolver::ENTRY_POINTS)
          perform_signature = ActionResolver.parameter_list(perform_method) if perform_method && perform_method[:params]&.any?

          job = { name: name, file: candidate.file }
          job[:active_job] = true if active
          job[:unknown_base] = true if unknown_base
          job[:que] = true if que
          job[:queue] = queue if queue
          job.merge!(retry_fields(name))
          job[:perform_signature] = perform_signature if perform_signature
          job[:entry_point] = perform_method[:name] if perform_method && perform_method[:name] != "perform"
          job.merge!(run_settings(name))
          job
        end.sort_by { |j| j[:name] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_jobs_from_source")
      end

      # What decides when a job runs, as its class (or the nearest base setting it) writes it.
      def run_settings(name)
        settings = {}
        priority = nearest_macro(name, :queue_with_priority)
        if priority
          value = priority[:values].first
          settings[:priority] = if priority[:block] then labelled(COMPUTED_PRIORITY, priority[:block])
          elsif value.is_a?(String) && value.match?(PROC_LITERAL) then labelled(COMPUTED_PRIORITY, value)
          else value
          end
        end
        commit = nearest_macro(name, :enqueue_after_transaction_commit=)
        settings[:enqueue_after_transaction_commit] = commit[:values].first.then { |v| v.is_a?(Symbol) ? ":#{v}" : v.to_s } if commit
        concurrency = nearest_macro(name, :limits_concurrency)
        settings[:concurrency] = written(job_candidates[concurrency[:owner]].source, concurrency) if concurrency
        found = declared(name)
        callbacks = Array(found.declarations[:macros]).select { |m| JOB_CALLBACKS.include?(m[:macro]) }
        settings[:callbacks] = callback_chains(callbacks).map { |m| squeezed(m[:text]) } if callbacks.any?
        settings.merge(continuation(name))
      end

      # Each chain (enqueue, perform, discard) as ActiveJob keeps it: appended in turn, `prepend: true` at the head.
      def callback_chains(callbacks)
        callbacks.group_by { |m| m[:macro].to_s.split("_").last }.values.flat_map do |chain|
          chain.each_with_object([]) { |m, list| (m[:option_nodes] || {})[:prepend].is_a?(Prism::TrueNode) ? list.unshift(m) : list.push(m) }
        end
      end

      CONTINUABLE = "ActiveJob::Continuable"

      # ActiveJob::Continuable (Rails 8.1) resumes a retried job at its first
      # unfinished step, so the steps perform runs, in order, decide what runs again.
      def continuation(name)
        continuable = chain_of(name).any? do |link|
          candidate_body(link).any? { |m| m[:macro] == :include && m[:values].map { |v| v.to_s.delete_prefix("::") }.include?(CONTINUABLE) }
        end
        return {} unless continuable

        ast = job_candidates[name].ast
        perform = ActionResolver.entry_point(ast[:methods])
        steps = ast[:macros].select do |m|
          m[:macro] == :step && m[:args].any? && perform && (perform[:offset]...perform[:end_offset]).cover?(m[:offset])
        end
        { continuable: true, steps: steps.sort_by { |m| m[:offset] }.map { |m| step_entry(m) } }
      end

      def step_entry(macro)
        step = { name: macro[:args].first.to_s, runs: macro[:proc_lines].any? ? "block" : "method" }
        options = macro[:option_values].slice(:isolated, :start)
        step[:options] = options.map { |key, value| "#{key}: #{value}" }.join(", ") if options.any?
        step
      end

      COMPUTED_PRIORITY = "computed by a block"

      def nearest_macro(name, macro)
        chain_of(name).each do |link|
          hit = candidate_body(link).reverse.find { |m| m[:macro] == macro }
          return hit.merge(owner: link) if hit
        end
        nil
      end

      # Sidekiq workers, read from source in both tiers: the class is not an
      # ActiveJob descendant, so reflection has no list to walk.
      WORKER_MIXINS = %w[Sidekiq::Job Sidekiq::Worker Sidekiq::IterableJob].freeze

      def extract_workers
        job_candidates.filter_map do |name, candidate|
          next unless worker?(name)
          next if base?(name)

          ast = candidate.ast
          throttle = ast[:macros].find { |m| m[:macro] == :sidekiq_throttle }
          entry = ActionResolver.entry_point(ast[:methods])
          # Everything a listing prints about a worker rides the record: the
          # tool holds the name and no source.
          calls = SourceCalls.calls_from(ast[:calls], own: name)

          {
            name: name,
            file: candidate.file,
            line_count: DeclaredConstant.own_line_count(candidate.source, candidate.declared) || candidate.source.lines.size,
            options: inherited_options(name),
            inherited_from: option_sources(name).presence,
            throttle: throttle && throttle_summary(throttle),
            entry_point: entry && entry[:name] != "perform" ? entry[:name] : nil,
            perform_signature: entry && entry[:params]&.any? ? ActionResolver.parameter_list(entry) : nil,
            calls: calls.any? ? calls : nil
          }.merge(retry_fields(name)).compact
        end.sort_by { |w| w[:name] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_workers")
      end

      # One class file. `declares` carries every constant in it, so a subclass
      # elsewhere can find its base here.
      Candidate = Data.define(:file, :source, :declared, :declares, :superclass, :nesting, :ast)

      # Every class in every job directory, one walk each. The kind of job waits for the
      # whole map: the mixin or ActiveJob ancestry is often on a base in another file.
      def job_candidates
        return @job_candidates if @job_candidates

        siblings = []
        @job_candidates = JOB_DIRS.each_with_object({}) do |kind, found|
          SourceScan.each(app.root, kind: kind) do |record|
            declarations = DeclaredConstant.declarations(record.source, path_name: record.path_name)
            next if declarations.empty?

            declaration = DeclaredConstant.declaration_for(declarations, record.path_name) || declarations.first
            name = job_name(declaration, record)
            found[name] ||= candidate(record, declaration, declarations)
            # Eager loading loads every class the file declares, so one beside it with a superclass is a candidate too.
            declarations.each do |sibling|
              next if sibling == declaration || !sibling.superclass || found.key?(sibling.name)

              found[sibling.name] = candidate(record, sibling, declarations)
              siblings << sibling.name
            end
          end
        end
        # A class beside the file's own is a job only by its chain: an error class with a perform is none.
        @job_candidates = @job_candidates.except(*siblings.reject { |name| worker?(name) || active_job?(name) || que_job?(name) })
        @candidate_names = nil
        @job_candidates
      end

      def candidate(record, declaration, declarations)
        source = DeclaredConstant.own_source(record.source, declaration.name)
        Candidate.new(
          file: record.file,
          source: source,
          declared: declaration.name,
          declares: declarations.map(&:name),
          superclass: declaration.superclass,
          nesting: declaration.nesting,
          ast: SourceIntrospector.walk_source(source, QUEUE_AS_LISTENERS.merge(
            methods: Listeners::MethodsListener,
            mixins:  Listeners::MixinsListener,
            calls:   SourceCalls.listener
          ))
        )
      end

      # A declaration that writes its own namespace names the job (the path may camelize
      # to Regular::Foo where the app says Jobs::Foo); otherwise the path carries it.
      def job_name(declaration, record)
        return declaration.name if declaration&.name&.include?("::")

        DeclaredConstant.resolve(record.source, record.path_name)
      end

      # Every name a candidate answers to, mapped to its key: a subclass's base is often
      # a second class in another file, not a file of its own.
      def candidate_names
        @candidate_names ||= job_candidates.each_with_object(job_candidates.keys.to_h { |name| [ name, name ] }) do |(name, candidate), index|
          candidate.declares.each { |declared| index[declared] ||= name }
        end
      end

      # The candidate a class inherits from, keyed the way the map keys it.
      def superclass_of(name)
        candidate = job_candidates[name] or return nil

        source_of = ->(constant) { (key = candidate_names[constant]) && job_candidates[key].source }
        SuperclassChain.resolve_in_scope(candidate.declared, candidate.superclass, nesting: candidate.nesting,
                                                                                   ancestors_of: SuperclassChain.ancestors_of(source_of)) do |qualified|
          candidate_names[qualified]
        end
      end

      # Whether the chain reaches ActiveJob. The job directories answer first, since a base
      # there is often namespace-relative; anything else goes through the autoload roots.
      def active_job?(name)
        reaches?(name, ACTIVE_JOB_BASES)
      end

      # Que jobs subclass Que::Job and define run rather than perform.
      def que_job?(name)
        reaches?(name, QUE_JOB_BASES)
      end

      def reaches?(name, bases, seen = [])
        return false if seen.include?(name)

        candidate = job_candidates[name] or return false
        parent = candidate.superclass or return false
        return true if bases.include?(parent)

        resolved = superclass_of(name)
        return reaches?(resolved, bases, seen + [ name ]) if resolved

        @superclass_lookup ||= SuperclassChain.lookup_for(app.root)
        SuperclassChain.to(candidate.source, bases: bases,
                           lookup: @superclass_lookup, only: candidate.declared).any?
      end


      def inherited_names
        @inherited_names ||= job_candidates.keys.filter_map { |name| superclass_of(name) }.uniq
      end

      # A Resque job is a bare class with a class-level perform, a PORO an instance one.
      # The class's own, not the file's: an error class beside a job has none.
      def performs?(methods)
        methods.any? { |m| m[:name] == "perform" }
      end

      # A throttle decides how fast a worker runs whatever the queue and the
      # pool allow, so a bracket carrying queue and retry without it reads as
      # the worker's constraints while leaving out the binding one. Rendered
      # from the source text: the limits are often expressions (1.minute),
      # which have no literal value to read.
      def throttle_summary(macro)
        nodes = macro[:option_nodes] || {}
        return nil if nodes.empty?

        nodes.filter_map { |key, node|
          next unless node.respond_to?(:slice)
          "#{key} #{RailsAiContext::Redaction.source_slice(NodeSource.text(node).gsub(/\s+/, " "))}"
        }.join(", ").presence
      end

      def worker?(name, seen = [])
        return false if seen.include?(name)

        candidate = job_candidates[name] or return false
        return true if candidate.ast[:macros].any? { |m|
          m[:macro] == :include && m[:values].flatten.map(&:to_s).any? { |v| WORKER_MIXINS.include?(v) }
        }

        parent = superclass_of(name) or return false
        worker?(parent, seen + [ name ])
      end

      def recurring_jobs
        RecurringSchedules.read(app.root, ->(file) { config_source(file)&.include?("good_job") ? config_assignments(file) : [] })
      end

      # Read as YAML so a path in a comment is no queue. Sidekiq's keys may be symbols or
      # sit under an env section, and a queue may carry a weight (`[critical, 2]`).
      # A value ERB computes is not known from source: no number for it, and a mark for a queue.
      def extract_sidekiq_config
        data = sidekiq_yml or return nil

        config = {}
        concurrency = sidekiq_value(data, "concurrency")
        config[:concurrency] = concurrency.to_i if concurrency && !ConfigYaml.marked?(concurrency.to_s)
        queues = Array(sidekiq_value(data, "queues"))
          .filter_map { |entry| (entry.is_a?(Array) ? entry.first : entry).to_s.presence }.uniq
        computed, named = queues.partition { |queue| ConfigYaml.marked?(queue) }
        config[:queues] = named if named.any?
        config[:queues_computed] = true if computed.any?
        config.empty? ? nil : config
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "extract_sidekiq_config")
      end

      SOLID_QUEUE_FILE = "config/queue.yml"

      # The queues Solid Queue's workers poll, from this environment's section or the
      # whole file; a worker that names none polls every queue, as QueueSelector reads it.
      def extract_solid_queue_config
        return nil unless solid_queue_adapter?

        data = ConfigYaml.read(app.root, SOLID_QUEUE_FILE, label: "Solid Queue", marker: ConfigYaml::ERB_OUTPUT)
        return nil unless data.is_a?(Hash)

        section = data[RailsAiContext.environment_name].is_a?(Hash) ? data[RailsAiContext.environment_name] : data
        workers = Array(section["workers"]).select { |worker| worker.is_a?(Hash) }
        return nil if workers.empty?

        queues = workers.flat_map { |worker| Array(worker["queues"]).map { |queue| queue.to_s.strip }.presence || [ "*" ] }
        computed, named = queues.uniq.partition { |queue| ConfigYaml.marked?(queue) }
        config = { file: SOLID_QUEUE_FILE, queues: named }
        config[:queues_computed] = true if computed.any?
        config
      end

      # Read from source in both tiers: production's adapter is the one queue.yml is for,
      # whatever the running environment uses. With no adapter in the config, the Gemfile decides.
      def solid_queue_adapter?
        adapters = app_config_files.flat_map do |relative|
          config_assignments(relative).select { |hit| hit[:assignment] && hit[:path] == %i[active_job queue_adapter] }
        end.map { |hit| hit[:value].to_s }
        adapters.any? ? adapters.include?("solid_queue") : GemfileGems.names(app.root).include?("solid_queue")
      end

      # Keys come back as strings whether the file writes `production:` or `:production:`,
      # as Sidekiq symbolizes them all.
      def sidekiq_yml
        data = ConfigYaml.read(app.root, "config/sidekiq.yml", label: "Sidekiq", marker: ConfigYaml::ERB_OUTPUT)
        data.is_a?(Hash) ? data : nil
      end

      # This environment's section, then the top level, then any other environment: a
      # queue list under `production:` alone is still what the app runs.
      def sidekiq_value(data, key)
        sections = [ data[RailsAiContext.environment_name], data ] + data.values
        sections.filter_map { |section| section[key] if section.is_a?(Hash) }.first
      end

      # The listing and the bases it leaves out, from one walk.
      def booted_mailers
        @booted_mailers ||= begin
          bases = []
          mailers = extract_mailers(bases)
          { mailers: mailers, bases: bases.uniq { |base| base[:name] }.sort_by { |base| base[:name] } }
        end
      end

      # Reflection names the base and its descendants; what it declares is in
      # its source.
      def booted_mailer_base(mailer)
        file = source_file_for(mailer)
        source = file && SafeFile.read(File.join(app.root.to_s, file))
        heirs = DeclaredConstant.carried(mailer.descendants).map(&:name)
        return { name: mailer.name, file: file, inherited_by: heirs.sort.presence }.compact unless source

        walked = SourceIntrospector.walk_source(source, {
          methods: Listeners::MethodsListener,
          macros: -> { Listeners::GenericMacroListener.new(ACTION_CALLBACKS + MAILER_DECLARATIONS) }
        })
        mailer_base_record(mailer.name, file, source, walked[:macros] || [], walked[:methods] || [], heirs)
      end

      def extract_mailers(bases)
        return [] unless defined?(ActionMailer::Base)

        # In development (config.eager_load = false), mailer files are not
        # loaded until first delivery. Without this, .descendants is empty
        # and mailers are reported as absent.
        EagerLoad.dir(app.root, kind: "app/mailers")
        load_mailers_outside_mailer_dirs

        ActionMailer::Base.descendants.filter_map do |mailer|
          # `descendants` is every mailer in the process, and a gem's is not
          # the app's however it is named.
          next if mailer.name.nil? || DeclaredConstant.renamed?(mailer) || !app_defined?(mailer)

          # Reflection with the app-base subtraction: `action_methods` stops
          # subtracting at the framework base, so a public helper on a
          # non-abstract ApplicationMailer would arrive as a deliverable
          # action - the mailer reading of the controller leak.
          actions = ActionResolver.deliverable_actions(
            ActionResolver.reflected_actions(mailer, kind: :mailer), callback_filters(mailer)
          )
          # A base other mailers inherit from is where the helpers they share
          # live. Rails dispatches on those, and no reader sends one.
          if SuperclassChain.abstract_base?(mailer.name, inherited: DeclaredConstant.carried(mailer.descendants).any?)
            bases << booted_mailer_base(mailer)
            next
          end

          file = source_file_for(mailer)
          entry = {
            name: mailer.name,
            file: file,
            actions: actions,
            delivery_method: mailer.delivery_method.to_s
          }.compact.merge(mailer_extras(mailer.name, file))
          actions.any? ? entry : entry.merge(no_action_detail(mailer))
        end.sort_by { |m| m[:name] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_mailers")
      end

      # A mailer in app/services or app/models loads only when something names it.
      def load_mailers_outside_mailer_dirs
        return if app.config.eager_load

        EagerLoad.files(mailer_parent_files(SourceScan.paths(app.root, kind: "app/mailers").map(&:file).to_set))
      end

      # The methods this mailer registers as action callbacks. A block filter
      # has no name to match, so only the symbol ones answer.
      def callback_filters(mailer)
        return [] unless mailer.respond_to?(:_process_action_callbacks)

        mailer._process_action_callbacks.map(&:filter).grep(Symbol)
      end

      # Where a mailer with no actions keeps its interface, such as `self.` methods that
      # fan a notification out to many recipients.
      def no_action_detail(mailer)
        walked = []
        outside = mailer.superclass
        while outside && app_defined?(outside)
          walked << outside.name
          outside = outside.superclass
        end
        { class_actions: callable_class_methods(mailer.singleton_methods(false).map(&:to_s)).sort,
          parent_class: inherited_from(walked, outside&.name) }.reject { |_k, v| v.nil? || v == [] }
      end

      # The parent past the app's own mailers that a mailer with no action of its own takes its actions from. None past
      # the app base, whose methods and everything above it are no actions, and none from Rails' own base.
      def inherited_from(walked, parent_name)
        return nil if walked.any? { |name| app_mailer_base?(name) }

        name = parent_name.to_s.delete_prefix("::")
        name unless name.empty? || name.start_with?("ActionMailer::", "AbstractController::") || app_mailer_base?(name)
      end

      def app_mailer_base?(name)
        ActionResolver.app_base_name?(name, kind: :mailer)
      end

      def callable_class_methods(names)
        names.reject { |n| n.start_with?("_") || MAILER_CLASS_CONFIG.include?(n) }
      end

      # ActionMailer's interceptor and observer hooks. A class or module under
      # app/mailers that implements one is registered with the framework, not
      # delivered by it: reporting an app's Interceptors::DefaultHeaders
      # as a mailer offered `delivering_email` as an email somebody can send.
      # Everything else in that directory stays - a mailer's actions are as
      # often written as modules mixed into one class as they are methods on
      # it, and one large app keeps 20 such modules holding every notification it
      # sends.
      MAILER_FRAMEWORK_HOOKS = %w[delivering_email previewing_email delivered_email].freeze

      MAILER_BASE = "ActionMailer::Base"

      # ActionMailer configuration a mailer sets on itself; none of it is an interface
      # callers use.
      MAILER_CLASS_CONFIG = %w[
        mailer_name default layout default_url_options controller_path abstract?
        register_interceptor register_observer delivery_method deliveries
      ].freeze

      ACTION_CALLBACKS = %i[
        before_action after_action around_action
        prepend_before_action prepend_after_action prepend_around_action
        append_before_action append_after_action append_around_action
        before_deliver after_deliver around_deliver
      ].freeze

      def source_mailers
        @source_mailers ||= begin
          scanned = source_classes("app/mailers", macros: ACTION_CALLBACKS + MAILER_DECLARATIONS + VISIBILITY_CALLS)
          candidates = scanned.reject { |klass| framework_hook?(klass) } +
                       mailers_outside_mailer_dirs(scanned.map(&:file))
          # A mixin under app/mailers holds a mailer's actions (an Emails::* module); a class
          # is a mailer only when its chain reaches one.
          parent_of = candidates.reject(&:mixin).to_h { |klass| [ klass.name, [ klass.parent_class, klass.nesting ] ] }
          klasses = candidates.select { |klass| klass.mixin || reaches_mailer?(klass.name, parent_of) }
          bases = abstract_mailer_bases(klasses.reject(&:mixin))
          mailers = klasses.reject { |klass| bases.include?(klass.name) }

          by_name = klasses.reject(&:mixin).to_h { |klass| [ klass.name, klass ] }
          { mailers: mailers.map { |klass| mailer_entry(klass, app_ancestors(klass, by_name, parent_of)) }.sort_by { |m| m[:name] },
            bases: bases.map do |base|
              klass = klasses.find { |k| k.name == base }
              heirs = mailers.reject(&:mixin).map(&:name).select { |name| inherits_from?(name, base, parent_of) }
              mailer_base_record(base, klass.file, klass.source, klass.macros, klass.methods, heirs)
            end }
        end
      end

      # The hook is often a class method, so the whole declared method list decides. Both
      # passes ask here, or the whole-app pass re-adds what this one dropped.
      def framework_hook?(klass)
        klass.methods.any? { |m| MAILER_FRAMEWORK_HOOKS.include?(m[:name].to_s) }
      end

      # ActionMailer::Base, or a gem parent the app does not define whose name ends in
      # Mailer. An app parent is followed through its autoload roots, cached in `parent_of`
      # as [parent, the nesting it is read in].
      def reaches_mailer?(name, parent_of, seen = [])
        parent, nesting = parent_of[name]
        return false if parent.nil? || seen.include?(name) || seen.size >= SuperclassChain::MAX_DEPTH
        return true if parent == MAILER_BASE

        app_parent = SuperclassChain.resolve_in_scope(name, parent, nesting: nesting) { |candidate| candidate if app_class?(candidate, parent_of) }
        return reaches_mailer?(app_parent, parent_of, seen + [ name ]) if app_parent

        parent.split("::").last.end_with?("Mailer")
      end

      # Whether the app defines `name`, recording the parent it names when the
      # source is found on an autoload root.
      def app_class?(name, parent_of)
        return true if parent_of.key?(name)

        source = mailer_lookup.call(name) or return false
        declaration = DeclaredConstant.declaration_named(DeclaredConstant.declarations(source, path_name: name), name)
        return false unless declaration

        parent_of[name] = [ declaration.superclass, declaration.nesting ]
        true
      end

      def mailer_lookup
        @mailer_lookup ||= SuperclassChain.lookup_for(app.root)
      end

      # A mailer's own declarations as written, the template formats of each action, and
      # its preview class: read from source in both tiers.
      def mailer_extras(name, file, source = nil, macros = nil, methods = nil)
        source ||= file && SafeFile.read(File.join(app.root.to_s, file))
        extras = {}
        if source
          unless macros
            walked = SourceIntrospector.walk_source(source, {
              macros: -> { Listeners::GenericMacroListener.new(ACTION_CALLBACKS + MAILER_DECLARATIONS) },
              methods: Listeners::MethodsListener
            })
            macros, methods = walked.values_at(:macros, :methods)
          end
          declares = SourceIntrospector.outside_defs(macros, methods).select { |m| (MAILER_DECLARATIONS + ACTION_CALLBACKS).include?(m[:macro]) }
                                                     .sort_by { |m| m[:offset] }.map { |m| written(source, m) }
          extras[:declares] = declares if declares.any?
        end
        templates = mailer_templates(name)
        extras[:templates] = templates if templates.any?
        extras[:preview] = mailer_previews[name] if mailer_previews[name]
        extras
      end

      # welcome.html.erb and welcome.text.erb are one action in two formats; a partial is no action.
      def mailer_templates(name)
        locales = -> { I18nIntrospector.available_locales(app) }
        dir = File.join(app.root.to_s, "app/views", name.underscore)
        PathResolver.glob(dir, "*").select { |path| File.file?(path) }.each_with_object({}) do |path, found|
          action, *, handler = File.basename(path).split(".")
          next if action.start_with?("_") || handler.nil?

          (found[action] ||= []) << (ViewFile.format_of(path, locales) || "any format")
        end.transform_values { |formats| formats.uniq.sort }.sort.to_h
      end

      DEFAULT_MAILER_PREVIEW_DIRS = %w[test/mailers/previews spec/mailers/previews].freeze
      MAILER_CONFIG_GLOBS = %w[config/application.rb config/environments/*.rb].freeze

      # Rails adds test/mailers/previews and rspec-rails spec/mailers/previews; the app adds the rest.
      def mailer_preview_dirs
        @mailer_preview_dirs ||= begin
          configured = mailer_config_walks.flat_map { |_relative, walked| Array(walked[:previews]) }
          (DEFAULT_MAILER_PREVIEW_DIRS + configured).uniq.select { |dir| Dir.exist?(File.join(app.root.to_s, dir)) }
        end
      end

      def app_config_files
        @app_config_files ||= MAILER_CONFIG_GLOBS.flat_map { |glob| PathResolver.glob(app.root, glob).sort }
          .reject { |path| PathResolver.linked_out?(path, app.root) }.map { |path| path.delete_prefix("#{app.root}/") }
      end

      def mailer_config_files
        @mailer_config_files ||= app_config_files.map { |relative| File.join(app.root.to_s, relative) } + PathResolver.initializer_paths(app.root)
      end

      # Only a file that mentions mail settings is walked; one walked already for another reader is reused.
      def mailer_config_walks
        @mailer_config_walks ||= mailer_config_files.filter_map do |path|
          relative = path.delete_prefix("#{app.root}/")
          next unless @config_file_walks&.key?(relative) || config_source(relative)&.match?(/action_mailer|register_(?:interceptor|observer)|load_defaults/)
          [ relative, config_walk(relative) ]
        end
      end

      # Mailer name => its preview class, file and the emails it previews.
      def mailer_previews
        @mailer_previews ||= mailer_preview_dirs.flat_map { |dir| PathResolver.glob(app.root, File.join(dir, "**/*_preview.rb")).sort }
          .each_with_object({}) do |path, found|
            next unless SafePath.contained?(File.realpath(path), app_root_real)

            source = SafeFile.read(path) or next
            declared = DeclaredConstant.declarations(source, path_name: File.basename(path, ".rb").camelize).find { |d| d.name.end_with?("Preview") } or next
            methods = SourceIntrospector.walk_source(source, { methods: Listeners::MethodsListener })[:methods]
            previews = ActionResolver.own_methods(methods, declared.name)
                                     .select { |m| m[:scope] == :instance && m[:visibility] == :public }.map { |m| m[:name] }
            found[declared.name.delete_suffix("Preview")] ||= { name: declared.name, file: path.delete_prefix("#{app.root}/"), methods: previews }
          rescue SystemCallError
            next
          end
      end

      REGISTER_CALLS = { "register_interceptor" => :interceptors, "register_interceptors" => :interceptors,
                         "register_observer" => :observers, "register_observers" => :observers }.freeze

      # Statically the deliver_later queue is the config's, else nil under load_defaults 6.1+ (ActiveJob's default).
      def mailer_settings(mailers, booted: false)
        settings = { interceptors: [], observers: [] }
        queue = nil
        queue_set = false
        version = nil
        mailer_config_walks.each do |relative, walked|
          Array(walked[:config]).each do |hit|
            next unless hit[:assignment] && hit[:path].first == :action_mailer && hit[:path].size == 2

            key = hit[:path].last
            if key == :deliver_later_queue_name && in_this_environment?(relative)
              queue_set = true
              queue = hit[:value]&.to_s
            end
            settings[key].concat(registered_all(hit, relative)) if settings.key?(key)
          end
          Array(walked[:calls]).each do |call|
            if call[:name] == "load_defaults"
              version = defaults_version(call[:arguments].first) if relative == "config/application.rb"
            else
              settings[REGISTER_CALLS[call[:name]]].concat(registered_all(call, relative))
            end
          end
        end
        if booted && defined?(ActionMailer::Base) && ActionMailer::Base.respond_to?(:deliver_later_queue_name)
          queue = ActionMailer::Base.deliver_later_queue_name&.to_s
        elsif !queue_set
          queue = version && version >= 6.1 ? nil : "mailers"
        end
        settings.transform_values! { |list| list.uniq { |entry| entry[:name] } }
        queue = Array(mailers).any? ? queue_name_from_part(queue.presence) : nil
        settings.merge(deliver_later_queue: queue, preview_paths: mailer_preview_dirs)
      end

      # Each argument of a register call or element of a config list, read off the listener's node facts.
      def registered_all(hit, relative)
        computed = Array(hit[:computed])
        constants = hit[:constants] || {}
        Array(hit[:arguments]).flatten.map { |name| registered(name, relative, computed: computed, constants: constants) }
      end

      # A symbol, string or constant name is the class ActionMailer camelizes it to.
      def registered(name, relative, computed: [], constants: {})
        text = name.to_s
        return { name: constants[text], file: relative } if constants[text]
        return { name: text.camelize.delete_prefix("::"), file: relative } if name.is_a?(Symbol) || (literal_name?(text) && !computed.include?(text))

        { name: text, file: relative, unresolved: true }
      end

      # A string value's characters, not Ruby source.
      def literal_name?(text)
        text.match?(%r{\A(?:::)?\w+(?:(?:/|::)\w+)*\z})
      end

      # A version that is not a literal is the running Rails's, past every cutoff.
      def defaults_version(arg)
        arg.to_s.match?(/\A\d+(\.\d+)?\z/) ? arg.to_s.to_f : Float::INFINITY
      end

      def in_this_environment?(relative)
        !relative.start_with?("config/environments/") || relative == "config/environments/#{RailsAiContext.environment_name}.rb"
      end

      # What a base hands every mailer inheriting it, each written the way the
      # app wrote it, the methods it defines, and who inherits it.
      MAILER_DECLARATIONS = %i[layout helper helper_method include default default_url_options=].freeze

      # `private :name` in a mailer hides a method it inherits, and `public :name` shows one.
      VISIBILITY_CALLS = %i[private protected public].freeze

      def mailer_base_record(name, file, source, macros, methods, heirs)
        declares = SourceIntrospector.outside_defs(macros, methods).select { |m| (MAILER_DECLARATIONS + ACTION_CALLBACKS).include?(m[:macro]) }
          .sort_by { |m| m[:offset] }.map { |m| written(source, m) }
        defined = ActionResolver.own_methods(methods, name).select { |m| m[:scope] == :instance }.map { |m| m[:name] }.uniq
        { name: name, file: file, declares: declares.presence, methods: defined.presence,
          inherited_by: heirs.uniq.sort.presence }.compact
      end

      # A macro call as the app wrote it, on one line.
      # Comments come out: a call written across lines with a note on each
      # (`helper :application, # for format_text`) folded them into the call.
      def written(source, macro)
        from = macro[:offset]
        text = source.byteslice(from...macro[:end_offset]).to_s
        comments = AstCache.parse_string(source)&.comments || []
        comments.map(&:location).select { |loc| loc.start_offset >= from && loc.end_offset <= macro[:end_offset] }
                .sort_by(&:start_offset).reverse_each do |loc|
          text = text.byteslice(0, loc.start_offset - from) + text.byteslice((loc.end_offset - from)..).to_s
        end
        squeezed(text)
      end

      def squeezed(text) = text.gsub(/\s+/, " ").gsub(/\(\s+/, "(").sub(/,?\s*\)\z/, ")").strip

      # A declaration is a call in the class body; the same name inside a
      # method - `default[:from]` in a `class << self` reader - is a use.
      def candidate_body(name)
        @candidate_bodies ||= {}
        @candidate_bodies[name] ||= SourceIntrospector.outside_defs(job_candidates[name].ast[:macros], job_candidates[name].ast[:methods])
      end

      # The app's own classes a class inherits from, nearest first.
      def app_ancestors(klass, by_name, parent_of)
        chain = []
        name = klass.name
        while chain.size < SuperclassChain::MAX_DEPTH
          superclass, nesting = parent_of[name]
          name = SuperclassChain.resolve_in_scope(name, superclass, nesting: nesting) { |candidate| candidate if by_name.key?(candidate) }
          break if name.nil? || name == klass.name || chain.any? { |ancestor| ancestor.name == name }

          chain << by_name[name]
        end
        chain
      end

      def inherits_from?(name, base, parent_of, seen = [])
        return false if seen.include?(name) || seen.size >= SuperclassChain::MAX_DEPTH

        superclass, nesting = parent_of[name]
        parent = SuperclassChain.resolve_in_scope(name, superclass, nesting: nesting) { |candidate| candidate if parent_of.key?(candidate) }
        return false unless parent
        return true if parent == base

        inherits_from?(parent, base, parent_of, seen + [ name ])
      end

      # The same question the booted tier asks its descendants, answered off
      # the parent each file names.
      def abstract_mailer_bases(klasses)
        named = klasses.map(&:name).select { |name| SuperclassChain.abstract_base_name?(name) }
        return [] if named.empty?

        inherited = klasses.filter_map do |klass|
          SuperclassChain.resolve_in_scope(klass.name, klass.parent_class, nesting: klass.nesting) do |candidate|
            candidate if named.include?(candidate)
          end
        end
        named.select { |name| SuperclassChain.abstract_base?(name, inherited: inherited.include?(name)) }.uniq.sort
      end

      # Regex prefilter over every app/ file (a mailer can live in app/models); the AST decides.
      MAILER_PARENT = /^\s*class\s+[\w:]+\s*<\s*(?:[\w:]*Mailer|ActionMailer::Base)\b/
      def mailers_outside_mailer_dirs(scanned_files)
        seen = scanned_files.to_set
        mailer_parent_files(seen).flat_map do |record|
          declarations = DeclaredConstant.declarations(record.source).select(&:superclass)
          next [] if declarations.empty?

          klass = walk_class(record, ACTION_CALLBACKS + MAILER_DECLARATIONS)
          next [] if klass.nil? || framework_hook?(klass)

          declarations.map { |d| klass.with(name: d.name, parent_class: d.superclass, nesting: d.nesting, mixin: false) }
        end
      end

      # A prefilter: the files it keeps are parsed, and the walk decides what is a mailer.
      CLASS_PARENT = /^\s*class\s+([\w:]+)\s*<\s*([\w:]+)/

      # Every .rb under app/ that names a mailer parent, or an app class that
      # does (`Weekly < BaseNotifier < ApplicationMailer`).
      def mailer_parent_files(seen)
        records = SourceScan.paths(app.root, kind: "app").to_a
        lines = records.to_h { |record| [ record.path, class_lines(record.path) ] }
        mailers = mailer_class_names(lines.values.flatten(1))
        records.filter_map do |record|
          next if seen.include?(record.file)
          next unless lines[record.path].any? { |_, parent, named| named || mailers.any? { |name| same_constant?(parent, name) } }

          source = SafeFile.read(record.path) or next
          record.with(source: source)
        end
      end

      # [class, parent, whether the parent is named like a mailer] per `class X < Y` line.
      def class_lines(path)
        found = []
        File.foreach(path) do |line|
          match = line.match(CLASS_PARENT) or next
          found << [ match[1], match[2], line.match?(MAILER_PARENT) ]
        end
        found
      rescue StandardError
        found
      end

      def mailer_class_names(lines)
        names = Set.new
        loop do
          found = lines.filter_map { |name, parent, named| name if named || names.any? { |known| same_constant?(parent, known) } }
          return names if found.all? { |name| names.include?(name) }

          names.merge(found)
        end
      end

      # Loose on purpose: a parent written inside or outside its namespace still matches.
      def same_constant?(written, declared)
        written = written.delete_prefix("::")
        written == declared || declared.end_with?("::#{written}") || written.end_with?("::#{declared}")
      end

      # The public methods of a mailer and of its app parents below the app base, each with the visibility the nearest
      # gives it; tagged STATIC, since a gem's base or a mixin can add actions only the booted tier sees.
      def mailer_entry(klass, ancestors)
        # The app base's public methods are no actions, as the booted tier subtracts them; its callbacks still filter.
        action_chain = [ klass, *ancestors.take_while { |declaring| !app_mailer_base?(declaring.name) } ]
        visibility = {}
        action_chain.each do |declaring|
          own = ActionResolver.own_methods(declaring.methods, declaring.name).select { |m| m[:scope] == :instance }
          own.each { |m| visibility[m[:name]] ||= m[:visibility] }
          declaring.macros.each do |m|
            m[:args].each { |name| visibility[name.to_s] ||= m[:macro] } if VISIBILITY_CALLS.include?(m[:macro])
          end
        end
        actions = ActionResolver.deliverable_actions(
          visibility.select { |name, seen| seen == :public && !name.start_with?("_") }.keys.sort,
          [ klass, *ancestors ].flat_map { |declaring| declaring.macros.select { |m| ACTION_CALLBACKS.include?(m[:macro]) }.flat_map { |m| m[:args] } }
        )

        entry = { name: klass.name, file: klass.file, actions: actions,
                  confidence: RailsAiContext::Confidence::STATIC }.merge(mailer_extras(klass.name, klass.file, klass.source, klass.macros, klass.methods))
        return entry if actions.any?

        class_actions = ActionResolver.own_methods(klass.methods, klass.name)
          .select { |m| m[:scope] == :class && m[:visibility] == :public }
          .map { |m| m[:name] }
        entry[:class_actions] = class_actions.sort if (class_actions = callable_class_methods(class_actions)).any?
        source = inherited_from(ancestors.map(&:name), (ancestors.last || klass).parent_class)
        entry[:parent_class] = source if source
        entry
      end

      def extract_channels_from_source
        # ApplicationCable holds the base Channel and Connection, neither of
        # which is a channel of the app's own.
        channel_sources.filter_map do |klass|
          next if klass.name.start_with?("ApplicationCable::")

          own = ActionResolver.own_methods(klass.methods, klass.name).select { |m| m[:scope] == :instance }
          names = own.map { |m| m[:name] }
          actions = own.select { |m| m[:visibility] == :public }.map { |m| m[:name] }
                       .reject { |m| CHANNEL_LIFECYCLE.include?(m) || m.start_with?("stream_") }
          { name: klass.name, file: klass.file,
            stream_methods: names.select { |m| m.start_with?("stream_") || m == "subscribed" },
            streams: extract_channel_streams(klass.macros),
            periodic: extract_channel_periodic(klass.macros),
            actions: actions.empty? ? nil : actions.uniq.sort,
            confidence: RailsAiContext::Confidence::STATIC }.compact
        end.sort_by { |c| c[:name] }
      end

      CHANNEL_LIFECYCLE = %w[subscribed unsubscribed].freeze

      # `identified_by` is a Connection macro: what every channel reads as its own
      # `current_user`. Read from source in both tiers, so both give one answer.
      def extract_connections
        channel_sources.filter_map do |klass|
          ids = extract_identified_by(klass.macros) or next
          { name: klass.name, file: klass.file, identified_by: ids }
        end.sort_by { |c| c[:name] }
      end

      # One walk of app/channels, shared by channels, connections and the booted tier.
      def channel_sources
        @channel_sources ||= source_classes("app/channels", macros: CHANNEL_MACROS)
      end

      # Class name, method list and file for every .rb of a kind, read from
      # the AST. Concerns stay out: Rails adds app/*/concerns as its own
      # autoload root, so what lives there is a mixin, not a mailer or a
      # channel.
      #
      # The name comes from the constant the source declares, with the path as
      # the fallback - see DeclaredConstant for which wins when. The path has
      # to stay in the picture because it is the only thing carrying the
      # namespace when the source does not: `class Channel` in
      # `application_cable/channel.rb` matches no base-class filter and no name
      # the booted app would report.
      def source_classes(kind, macros: [])
        SourceScan.each(app.root, kind: kind).filter_map do |record|
          next if record.source.empty?

          walk_class(record, macros)
        end
      end

      SourceClass = Data.define(:name, :methods, :file, :macros, :parent_class, :nesting, :mixin, :source)

      # The methods are the file's, since a mailer's actions are often on a mixin; a file
      # declaring a mailer and an interceptor is read as one, and the hook drops both.
      def walk_class(record, macros)
        listeners = { methods: Listeners::MethodsListener }
        listeners[:macros] = -> { Listeners::GenericMacroListener.new(macros) } if macros.any?
        walked = SourceIntrospector.walk_source(record.source, listeners)

        declarations = DeclaredConstant.declarations(record.source, path_name: record.path_name)
        name = declarations.map(&:name).find { |n| n.casecmp?(record.path_name) } ||
               DeclaredConstant.resolve(record.source, record.path_name)
        own = declarations.find { |d| d.name == name }
        SourceClass.new(name: name, methods: walked[:methods] || [], file: record.file,
                        macros: walked[:macros] || [],
                        parent_class: own&.superclass, nesting: own&.nesting,
                        mixin: declarations.empty?, source: record.source)
      rescue StandardError, ScriptError => e
        RailsAiContext.debug_fail(e, nil, label: "source_classes for #{record.path}")
      end

      # The file a loaded class was read from, root-relative; nil when the
      # constant has no source location, it lies outside the app, or a symlink
      # carries it out of the app. Compared as real paths, the way app_defined?
      # does, so a symlinked root keeps it.
      def source_file_for(klass)
        location = Object.const_source_location(klass.name)&.first
        return nil unless location

        real = File.realpath(location)
        root = app.root.to_s
        return nil unless SourceScan.under_root?(location, real, root, app_root_real) && !PathResolver.linked_out?(location, root)

        SourceScan.relative_file(location, real, root, app_root_real)
      rescue NameError, ArgumentError, TypeError, SystemCallError
        nil
      end

      def extract_channels
        return [] unless defined?(ActionCable::Channel::Base)

        # In development (config.eager_load = false), channel files are not
        # loaded until a client subscribes. Without this, .descendants is empty
        # and the entire channels array is missing from the introspector output.
        EagerLoad.dir(app.root, kind: "app/channels")

        ActionCable::Channel::Base.descendants.filter_map do |channel|
          next if channel.name.nil? || channel.name == "ApplicationCable::Channel" || DeclaredConstant.renamed?(channel)

          file = source_file_for(channel)
          macros = channel_sources.find { |klass| klass.file == file }&.macros ||
                   channel_macros(channel_source(channel))

          {
            name:           channel.name,
            file:           file,
            stream_methods: (channel.instance_methods(false) + channel.private_instance_methods(false))
              .select { |m| m.to_s.start_with?("stream_") || m == :subscribed }
              .map(&:to_s),
            identified_by:  extract_identified_by(macros),
            streams:        extract_channel_streams(macros),
            periodic:       extract_channel_periodic(macros),
            actions:        extract_channel_actions(channel)
          }.compact
        end.sort_by { |c| c[:name] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_channels")
      end

      def channel_source(channel)
        path = channel_absolute_path(channel)
        return nil unless path && File.exist?(path) && !PathResolver.linked_out?(path, app.root)
        RailsAiContext::SafeFile.read(path)
      end

      def channel_absolute_path(channel)
        method_source = channel.instance_methods(false).first
        return nil unless method_source
        location = channel.instance_method(method_source).source_location
        location&.first
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "channel_absolute_path")
      end

      # One walk for every channel macro: the three readers below filter what
      # it found rather than parsing the file again apiece.
      def channel_macros(source)
        return [] unless source
        SourceIntrospector.walk_source(source, {
          channel: -> { Listeners::GenericMacroListener.new(CHANNEL_MACROS) }
        })[:channel]
      end

      # `identified_by :current_user, :tenant` - declared on ApplicationCable::Connection,
      # but channels can also use it. Returns array of attribute names.
      def extract_identified_by(macros)
        hits = macros.select { |hit| hit[:macro] == :identified_by }
        return nil if hits.empty?
        hits.flat_map { |hit| hit[:args].map(&:to_s) }.uniq
      end

      # `stream_from "channel_name"` and `stream_for object` - what the channel broadcasts.
      def extract_channel_streams(macros)
        from_targets = macros.select { |hit| hit[:macro] == :stream_from }.filter_map { |hit| hit[:values].first&.to_s }
        for_targets  = macros.select { |hit| hit[:macro] == :stream_for }.filter_map { |hit| hit[:values].first&.to_s }
        result = {}
        result[:stream_from] = from_targets.uniq if from_targets.any?
        result[:stream_for]  = for_targets.uniq  if for_targets.any?
        result.empty? ? nil : result
      end

      # `periodically :method_name, every: 3.seconds` or `periodically every: 3.seconds do`.
      # The interval keeps its source form so lambdas like `-> { current_user.interval }`
      # survive whole.
      def extract_channel_periodic(macros)
        timers = macros.select { |hit| hit[:macro] == :periodically }.map do |hit|
          method_name = hit[:args].first
          timer = method_name ? { method: method_name.to_s } : { block: true }
          timer.merge(every: hit[:option_values][:every].to_s)
        end
        timers.any? ? timers : nil
      end

      # RPC actions = public instance methods that aren't lifecycle hooks or stream helpers.
      def extract_channel_actions(channel)
        actions = channel.public_instance_methods(false).reject do |m|
          CHANNEL_LIFECYCLE.include?(m.to_s) || m.to_s.start_with?("stream_")
        end
        actions.empty? ? nil : actions.map(&:to_s).sort
      end
    end
  end
end
