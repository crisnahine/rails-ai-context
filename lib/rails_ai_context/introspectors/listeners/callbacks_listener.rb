# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # Detects ActiveRecord callback declarations via Prism AST:
      # before_validation, after_save, after_commit, etc.
      class CallbacksListener < BaseListener
        include WithOptionsScope
        include OwnerScope

        CALLBACK_METHODS = %i[
          before_validation after_validation
          before_save after_save around_save
          before_create after_create around_create
          before_update after_update around_update
          before_destroy after_destroy around_destroy
          after_commit after_rollback
          after_create_commit after_update_commit after_destroy_commit
          after_save_commit
          after_touch after_initialize after_find
        ].to_set.freeze

        INLINE_BLOCK = "[inline_block]"

        # turbo-rails' broadcast macros are callbacks too: each declares a
        # commit callback per event, a lambda running the method named here
        # (Turbo::Broadcastable::ClassMethods).
        BROADCASTS = {
          broadcasts: { "after_create_commit" => "broadcast_action_later_to", "after_update_commit" => "broadcast_replace_later",
                        "after_destroy_commit" => "broadcast_remove" },
          broadcasts_to: { "after_create_commit" => "broadcast_action_later_to", "after_update_commit" => "broadcast_replace_later_to",
                           "after_destroy_commit" => "broadcast_remove_to" },
          broadcasts_refreshes: { "after_create_commit" => "broadcast_refresh_later_to", "after_update_commit" => "broadcast_refresh_later",
                                  "after_destroy_commit" => "broadcast_refresh" },
          broadcasts_refreshes_to: { "after_commit" => "broadcast_refresh_later_to" }
        }.freeze

        # Macros that call args.extract_options!, so a trailing braced hash is options, not a filter.
        EXTRACTS_OPTIONS = %i[
          before_validation after_validation after_commit after_rollback
          after_create_commit after_update_commit after_destroy_commit after_save_commit
        ].to_set.freeze

        # `before_<event>` on a chain `define_model_callbacks` makes; outside the file that defines it
        # (Paperclip's has_attached_file), only the booted model's chains say it is one.
        MODEL_CALLBACK = /\A(?:before|after|around)_(\w+)\z/
        CHAIN_MACRO = :define_model_callbacks

        # `library_chains: true` also keeps a callback on a chain the file does not define, under
        # `library_chain`, for a caller that checks the model holds that chain.
        def initialize(library_chains: false)
          super()
          @library_chains = library_chains
        end

        def on_call_node_enter(node)
          return record_skip(node) if node.name == :skip_callback && in_scope?(node)
          return record_set_callback(node) if node.name == :set_callback && in_scope?(node)
          return record_broadcasts(node) if BROADCASTS.key?(node.name) && in_scope?(node)
          return record_defined(node) if node.name == CHAIN_MACRO && in_scope?(node)

          standard = CALLBACK_METHODS.include?(node.name)
          chain = MODEL_CALLBACK.match(node.name.to_s)&.[](1) unless standard
          return unless (standard || chain) && in_scope?(node)

          library_chain = chain unless defined_here.include?(node.name)
          return if library_chain && !@library_chains

          # Sources, not literals: a lambda condition reads as the line the
          # file holds rather than as a marker.
          hash = options_hash(node)
          options = scope_options(receiver_name(node)).merge(extract_keyword_sources(node)).merge(hash_sources(hash))
          emit(node, resolve_callback_types(node.name, options), callback_targets(node, hash), options, library_chain: library_chain)
        end

        ON_EVENT = "after_commit_on_"

        # Every commit spelling lands in the one after-commit kind of one chain.
        def self.chain_key(type)
          type.to_s.match?(/\Aafter_(\w+_)?commit/) ? "after_commit" : type.to_s
        end

        def self.transaction?(type)
          type.to_s.match?(/\Aafter_(\w+_)?(commit|rollback)/)
        end

        def self.after?(type)
          type.to_s.start_with?("after_")
        end

        # `after_commit on: :create` resolves to a type that names its event.
        def self.names_event?(type)
          type.to_s.start_with?(ON_EVENT)
        end

        # What a broadcast macro's callbacks are listed as. Not a bare name:
        # the model has no method of it, and Rails keeps each of its lambdas
        # where it merges two callbacks of one method name.
        def self.broadcast_target(macro)
          "#{macro} (turbo-rails)"
        end

        # The event such a type names, `"create"`, or nil.
        def self.event(type)
          type.to_s.delete_prefix(ON_EVENT) if names_event?(type)
        end

        private

        KINDS = %w[before after around].freeze

        # Rails' skip_callback; the kind defaults to :before, as normalize_callback_params does.
        def record_skip(node)
          positional = (node.arguments&.arguments || []).reject { |a| a.is_a?(Prism::KeywordHashNode) }
          event, *rest = positional.map { |a| literal_string(a) || one_line_source(a) }
          return unless event && literal_string(positional.first)

          kind = KINDS.include?(rest.first) ? rest.shift : "before"
          options = scope_options(receiver_name(node)).merge(extract_keyword_sources(node))
          rest.each do |method_name|
            @results << {
              name:       "skip_callback",
              type:       "#{kind}_#{event}",
              method:     method_name,
              skip:       true,
              options:    options,
              owner:      @owner_stack.dup,
              location:   node.location.start_line,
              confidence: confidence_for(node)
            }
          end
        end

        # Rails' set_callback(:event, :kind, *filters): the kind defaults to :before, and unlike the
        # model macros it adds no implicit prepend, so the record carries `prepend` only when written.
        def record_set_callback(node)
          positional = (node.arguments&.arguments || []).reject { |a| a.is_a?(Prism::KeywordHashNode) }
          event = literal_string(positional.first)
          return unless event

          rest = positional.drop(1)
          kind = KINDS.include?(literal_string(rest.first)) ? literal_string(rest.shift) : "before"
          type = "#{kind}_#{event}"
          library_chain = event unless CALLBACK_METHODS.include?(type.to_sym) || defined_here.include?(type.to_sym)
          return if library_chain && !@library_chains

          targets = (node.block ? [ [ INLINE_BLOCK, RailsAiContext::Confidence::INFERRED ] ] : []) + rest.map do |arg|
            (name = literal_string(arg)) ? [ name, confidence_for(node) ] : [ proc_argument?(arg) ? INLINE_BLOCK : one_line_source(arg), RailsAiContext::Confidence::INFERRED ]
          end
          options = scope_options(receiver_name(node)).merge(extract_keyword_sources(node))
          emit(node, [ type ], targets, options, library_chain: library_chain)
        end

        # Each filter Rails registers, in its order: the block first, then every positional
        # argument. An object (`Normalizer.new`) is kept as written; a lambda names nothing.
        def callback_targets(node, options_hash)
          positional = (node.arguments&.arguments || []).reject { |a| a.is_a?(Prism::KeywordHashNode) || a.equal?(options_hash) }
          targets = node.block ? [ [ INLINE_BLOCK, RailsAiContext::Confidence::INFERRED ] ] : []
          targets + positional.map do |arg|
            if (name = literal_string(arg)) then [ name, confidence_for(node) ]
            elsif proc_argument?(arg) then [ INLINE_BLOCK, RailsAiContext::Confidence::INFERRED ]
            else [ one_line_source(arg), confidence_for(node) ]
            end
          end
        end

        def options_hash(node)
          last = node.arguments&.arguments&.last
          last if last.is_a?(Prism::HashNode) && EXTRACTS_OPTIONS.include?(node.name)
        end

        def hash_sources(hash)
          return {} unless hash

          hash.elements.each_with_object({}) do |assoc, h|
            h[extract_key(assoc.key)] = value_or_source(assoc.value) if assoc.is_a?(Prism::AssocNode)
          end
        end

        def defined_here
          @defined_here ||= Set.new
        end

        def record_defined(node)
          only = Array(extract_keyword_options(node)[:only]).map(&:to_s)
          kinds = only.empty? ? KINDS : KINDS & only
          extract_symbol_args(node).each { |event| kinds.each { |kind| defined_here << :"#{kind}_#{event}" } }
        end

        def emit(node, callback_types, targets, options, library_chain: nil)
          targets.each do |method_name, confidence|
            callback_types.each do |callback_type|
              record = {
                # The declared macro, so a renderer can print what the file
                # says instead of the resolved type.
                name:       node.name.to_s,
                type:       callback_type,
                method:     method_name,
                options:    options,
                owner:      @owner_stack.dup,
                location:   node.location.start_line,
                confidence: confidence
              }
              # A block has no method whose body could be read; its declaration is its source.
              record.merge!(declaration(node)) if method_name == INLINE_BLOCK
              record[:library_chain] = library_chain if library_chain
              @results << record
            end
          end
        end

        def record_broadcasts(node)
          BROADCASTS[node.name].each do |type, runs|
            @results << {
              name:       node.name.to_s,
              type:       type,
              method:     self.class.broadcast_target(node.name),
              # Its options are the broadcast's rendering, never a callback condition.
              options:    {},
              runs:       runs,
              owner:      @owner_stack.dup,
              location:   node.location.start_line,
              confidence: confidence_for(node)
            }.merge(declaration(node))
          end
        end

        # The call as the file writes it, at the file's indentation.
        def declaration(node)
          { source: (" " * node.location.start_column) + NodeSource.text(node), end_location: node.location.end_line }
        end

        # `after_commit on: :create` is the after_commit_on_create type. One
        # declaration for several events stays one callback, its on: kept.
        def resolve_callback_types(name, options)
          events = Array(options[:on])
          name == :after_commit && events.one? ? [ "#{ON_EVENT}#{events.first}" ] : [ name.to_s ]
        end
      end
    end
  end
end
