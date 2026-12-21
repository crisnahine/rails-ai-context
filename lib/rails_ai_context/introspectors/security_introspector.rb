# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Inspects Rails security configuration NOT already covered by
    # `auth_introspector` (Devise/Pundit/etc). Captures the framework-level
    # controls: CSRF, force_ssl, HSTS, host_authorization, PermissionsPolicy,
    # ContentSecurityPolicy directives, cookie config, browser-version gates.
    class SecurityIntrospector < Base
      extend StaticTier
      static_tier :runtime_only

      def call
        {
          force_ssl: !!app.config.force_ssl,
          ssl_options: extract_ssl_options,
          host_authorization: extract_host_authorization,
          content_security_policy: extract_csp,
          permissions_policy: extract_permissions_policy,
          csrf: extract_csrf,
          cookies: extract_cookie_config,
          allow_browser: extract_allow_browser,
          signed_global_id: extract_signed_gid
        }
      end

      private

      def extract_ssl_options
        options = app.config.respond_to?(:ssl_options) ? app.config.ssl_options : nil
        return {} unless options.is_a?(Hash) && options.any?

        result = {}
        hsts = options[:hsts]
        if hsts.is_a?(Hash)
          result[:hsts] = hsts.slice(:expires, :subdomains, :preload).transform_values { |v| v.is_a?(ActiveSupport::Duration) ? v.to_s : v }
        elsif hsts == true || hsts == false
          result[:hsts] = hsts
        end
        result[:redirect] = options[:redirect] if options.key?(:redirect)
        result[:secure_cookies] = options[:secure_cookies] if options.key?(:secure_cookies)
        result
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "extract_ssl_options")
      end

      def extract_host_authorization
        hosts = app.config.respond_to?(:hosts) ? app.config.hosts : []
        exclude = app.config.respond_to?(:host_authorization) ? app.config.host_authorization : nil

        entry = { hosts: Array(hosts).map(&:to_s) }
        entry[:options] = exclude.keys.map(&:to_s) if exclude.is_a?(Hash) && exclude.any?
        entry
      rescue => e
        RailsAiContext.debug_fail(e, { hosts: [] }, label: "extract_host_authorization")
      end

      # The config files Rails loads for the environment, last loaded first: an initializer's policy
      # replaces one config/application.rb or the environment file set. Rails loads only
      # config/environments/<env>.rb, so another environment's policy is not this app's.
      def self.config_files(root)
        env = RailsAiContext.environment_name
        PathResolver.initializer_paths(root).reverse +
          PathResolver.environment_paths(root).select { |path| File.basename(path, ".rb") == env } +
          [ File.join(root, "config/application.rb") ].select { |path| File.file?(path) }
      end

      # The `config.<name> do |policy| ... end` calls that may set the policy Rails holds, last run first: each
      # replaces the one before, so the list ends at the first whose conditions hold, after any it cannot read.
      # The generator's initializer ships with every line commented out, and a comment sets nothing.
      def self.policy_sources(root, name)
        found = []
        config_files(root).each do |path|
          # A prefilter: most config files never name the policy, and the parse decides on the rest.
          next unless SafeFile.read(path)&.include?(name.to_s)

          blocks = SourceIntrospector.walk(path, { policy: -> { Listeners::PolicyBlockListener.new(names: [ name ]) } })[:policy]
          blocks.reverse_each do |block|
            next if block[:holds] == false

            found << block.merge(path: path)
            return found if block[:holds]
          end
        end
        found
      end

      def extract_csp
        # Rails' own answer: nil until a config file, an initializer or a gem sets a policy.
        return { configured: false } if app.config.content_security_policy.nil?

        # Rails reads report_only from config at each request, whichever file assigned it.
        report_only = app.config.respond_to?(:content_security_policy_report_only) && !!app.config.content_security_policy_report_only
        sources = self.class.policy_sources(root, :content_security_policy)
        return { configured: true, report_only: report_only } if sources.empty?

        { configured: true, report_only: report_only }.merge(policy_entry(sources, :directive, :value, 30))
      rescue => e
        RailsAiContext.debug_fail(e, { configured: false }, label: "extract_csp")
      end

      def extract_permissions_policy
        return { configured: false } unless app.config.respond_to?(:permissions_policy) && !app.config.permissions_policy.nil?

        sources = self.class.policy_sources(root, :permissions_policy)
        return { configured: true } if sources.empty?

        { configured: true }.merge(policy_entry(sources, :feature, :allowlist))
      rescue => e
        RailsAiContext.debug_fail(e, { configured: false }, label: "extract_permissions_policy")
      end

      # The block read first, and when its condition cannot be read, the one Rails runs otherwise.
      def policy_entry(sources, name_key, value_key, limit = nil)
        source, *rest = sources
        directives = policy_directives(source[:call], name_key, value_key)
        entry = { file: source[:path].sub("#{root}/", ""), directives: limit ? directives.first(limit) : directives }
        return entry unless source[:condition]

        entry.merge(condition: source[:condition], condition_unread: true, otherwise: (policy_entry(rest, name_key, value_key, limit) unless rest.empty?)).compact
      end

      # The `<param>.<name> <args>` calls in the policy's own block, where param is what the block
      # names the policy Rails yields to it. A block passed as `&block` is not read.
      def policy_directives(call, name_key, value_key)
        block = call.block
        return [] unless block.is_a?(Prism::BlockNode)

        param = RespondToBlock.collector(block, unnamed: nil)
        return [] unless param

        AstWalk.each(block).filter_map do |node|
          next unless node.is_a?(Prism::CallNode) && RespondToBlock.collector?(node.receiver, param)

          value = (node.arguments&.arguments || []).map { |a| format_policy_arg(a) }.join(", ")
          { name_key => node.name.to_s, value_key => value } unless value.empty?
        end
      end

      def format_policy_arg(node)
        case node
        when Prism::SymbolNode then ":#{node.value}"
        when Prism::StringNode then "'#{node.unescaped}'"
        when Prism::SplatNode then "*#{format_policy_arg(node.expression)}"
        else RailsAiContext::Redaction.source_slice(NodeSource.text(node)) rescue ""
        end
      end

      SKIP_CONDITIONS = %i[only except if unless].freeze

      def extract_csrf
        app_controller = File.join(root, "app/controllers/application_controller.rb")
        hits = File.exist?(app_controller) ? SourceIntrospector.walk(app_controller, {
          csrf: -> { Listeners::GenericMacroListener.new(:protect_from_forgery, :skip_forgery_protection, :skip_before_action) }
        })[:csrf] : []
        protect = hits.find { |h| h[:macro] == :protect_from_forgery }
        skips = hits.select { |h| h[:macro] == :skip_forgery_protection || (h[:macro] == :skip_before_action && h[:args].include?(:verify_authenticity_token)) }
        # A skip limited by only:/except:/if:/unless: leaves the check on for every other action.
        whole_skips, partial_skips = skips.partition { |h| (h[:options].keys & SKIP_CONDITIONS).empty? }
        skip = whole_skips.first

        protection = forgery_protection(protect, skip)
        return { default: "not included (ActionController::API)" } if protection == :not_included

        result = { default: protection == :off ? "off (verify_authenticity_token does not run)" : "enabled" }
        return result unless File.exist?(app_controller)

        if protect
          opts = protect[:options]
          result[:protect_from_forgery] = opts.map { |k, v| "#{k}: #{v.inspect}" }.join(", ") if opts.any?
          # Fall back to args string if no keyword options
          if opts.empty? && protect[:args].any?
            result[:protect_from_forgery] = protect[:args].map { |a| ":#{a}" }.join(", ")
          end
        end
        if skip && (protect.nil? || protection == :off)
          label = skip[:macro] == :skip_forgery_protection ? "skip_forgery_protection" : "skip_before_action :verify_authenticity_token"
          result[:default] = "skipped (#{label} present)"
        end
        if partial_skips.any? && !skip && protection == :enabled
          result[:skipped_for] = partial_skips.map { |h| h[:options].slice(*SKIP_CONDITIONS).map { |k, v| "#{k}: #{v.inspect}" }.join(", ") }.join("; ")
        end

        per_request_token = app.config.action_controller.respond_to?(:per_form_csrf_tokens) ? app.config.action_controller.per_form_csrf_tokens : nil
        result[:per_form_csrf_tokens] = !!per_request_token unless per_request_token.nil?

        origin_check = app.config.action_controller.respond_to?(:forgery_protection_origin_check) ? app.config.action_controller.forgery_protection_origin_check : nil
        result[:origin_check] = !!origin_check unless origin_check.nil?
        result
      rescue => e
        RailsAiContext.debug_fail(e, { default: "unknown" }, label: "extract_csrf")
      end

      # The loaded class answers what Rails runs: tokens are checked only when protect_from_forgery
      # added the verify_authenticity_token callback. Where it cannot be loaded, the file's chain and
      # macros decide, and Base adds the callback only under default_protect_from_forgery.
      def forgery_protection(protect, skip)
        klass = begin
          "ApplicationController".safe_constantize
        rescue StandardError, ScriptError
          nil
        end
        unless klass.is_a?(Class)
          return :not_included if ControllerSettings.api?("ApplicationController", root)

          return !skip && (protect || app.config.action_controller.default_protect_from_forgery) ? :enabled : :off
        end
        return :not_included unless klass.ancestors.include?(ActionController::RequestForgeryProtection)

        verifies = klass._process_action_callbacks.any? { |cb| cb.kind == :before && cb.filter == :verify_authenticity_token }
        verifies ? :enabled : :off
      end

      def extract_cookie_config
        session = app.config.session_options
        result = {}
        if session.is_a?(Hash)
          [ :key, :secure, :httponly, :same_site, :domain, :path, :expire_after ].each do |key|
            result[key] = serializable(session[key]) if session.key?(key)
          end
        end
        result
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "extract_cookie_config")
      end

      # Rails 7.2 introduced `allow_browser` to block unsupported browsers.
      # Scan controllers for the declaration + any `versions:` argument.
      def extract_allow_browser
        findings = []
        SourceScan.each(root, kind: "app/controllers").first(2000).each do |record|
          ast = SourceIntrospector.walk_source(record.source, {
            browser: -> { Listeners::GenericMacroListener.new(:allow_browser) }
          })
          ast[:browser].each do |hit|
            args_str = hit[:options].map { |k, v| "#{k}: #{format_ast_value(v)}" }.join(", ")
            args_str = hit[:args].map { |a| ":#{a}" }.join(", ") if args_str.empty? && hit[:args].any?
            findings << { file: record.file, args: args_str }
          end
        end
        findings
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_allow_browser")
      end

      def format_ast_value(value)
        case value
        when Symbol then ":#{value}"
        when Array then "[#{value.map { |v| format_ast_value(v) }.join(", ")}]"
        when Hash then "{ #{value.map { |k, v| "#{k}: #{format_ast_value(v)}" }.join(", ")} }"
        when String then "\"#{value}\""
        else value.to_s
        end
      end

      def extract_signed_gid
        sgid_expiration = app.config.respond_to?(:global_id) && app.config.global_id.respond_to?(:expires_in) ? app.config.global_id.expires_in : nil
        { expires_in: sgid_expiration&.to_s }.compact
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "extract_signed_gid")
      end

      # Rails 8 defaults same_site to a lambda. Left alone it reaches
      # .ai-context.json as an address that answers nothing and moves every
      # boot, so the file is rewritten on every run. Nested one level down it
      # is worse: the encoder renders it `{}`, which reads as a setting the app
      # left empty.
      def serializable(value)
        case value
        when Symbol then value.to_s
        when Hash then value.each_with_object({}) { |(key, nested), result| result[key.to_s] = serializable(nested) }
        when Array then value.map { |nested| serializable(nested) }
        when Proc then Confidence::AT_REQUEST
        else value
        end
      end
    end
  end
end
