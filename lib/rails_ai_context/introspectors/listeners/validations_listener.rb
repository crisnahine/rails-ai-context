# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # Detects validation macro calls via Prism AST:
      # validates, validates_presence_of, validates_uniqueness_of, etc.
      # Also detects custom `validate :method_name` calls.
      class ValidationsListener < BaseListener
        include WithOptionsScope
        include OwnerScope

        VALIDATES_METHODS = %i[
          validates validates_presence_of validates_uniqueness_of
          validates_format_of validates_length_of validates_numericality_of
          validates_inclusion_of validates_exclusion_of validates_confirmation_of
          validates_acceptance_of validates_associated
        ].to_set.freeze

        # Every key `validates` does not treat as a validator of its own:
        # Rails' own default keys, plus `message`, which Rails rejects at this
        # level and apps still write. What is left names a validator, which is
        # why an app's own validator can be written as an option key at all.
        SHARED_OPTIONS = %i[if unless on allow_nil allow_blank strict message].to_set.freeze

        def on_call_node_enter(node)
          return unless in_scope?(node)

          if VALIDATES_METHODS.include?(node.name)
            extract_validation(node)
          elsif node.name == :validates_with
            extract_validates_with(node)
          elsif node.name == :validate
            extract_custom_validate(node)
          elsif node.name == :has_secure_password
            extract_secure_password(node)
          elsif node.name == :devise
            extract_devise(node)
          elsif node.name == :enum
            extract_enum_validate(node)
          elsif node.name.start_with?("validates_")
            # A gem's macro (`validates_date`) is still a validation the model
            # declares, listed under its own name since its kind is the gem's.
            record(node, node.name, extract_symbol_args(node), declared_options(node))
          end
        end

        private

        def extract_validation(node)
          attributes = extract_symbol_args(node)
          options    = declared_options(node)
          arguments = node.arguments&.arguments || []
          # `validates field, length: ...` in a loop names its attribute at run time.
          computed = arguments.reject { |a| a.is_a?(Prism::KeywordHashNode) || literal_string(a) }
          # Rails takes a trailing hash expression after the attributes as the
          # options (`extract_options!`): computed options, not an attribute.
          options_source = filtered(computed.pop.slice) if attributes.any? && computed.any? && computed.last.equal?(arguments.last) &&
                                                 !arguments.any?(Prism::KeywordHashNode) && !computed.last.is_a?(Prism::SplatNode)
          computed = computed.map { |arg| filtered(arg.slice) }
          # `validates :x` with no rule at all declares nothing (Rails raises).
          return if node.name == :validates && options.empty? && computed.empty? && options_source.nil? && attributes.any?

          # For `validates :email, presence: true, uniqueness: true`
          # split into per-validator-kind entries
          kinds  = node.name == :validates ? options.reject { |k, _| SHARED_OPTIONS.include?(k) } : {}
          # Rails skips a validator whose option is false: `presence: false` requires nothing.
          if kinds.any?
            kinds = kinds.reject { |_, value| value == false }
            return if kinds.empty?
          end
          shared = options.select { |k, _| SHARED_OPTIONS.include?(k) }

          if kinds.any?
            kinds.each do |kind, kind_opts|
              opts = kind_opts.is_a?(Hash) ? shared.merge(kind_opts) : shared
              record(node, kind, attributes, opts, computed: computed)
            end
          else
            # Legacy-style: validates_presence_of :email
            record(node, node.name.to_s.sub(/\Avalidates_/, "").sub(/_of\z/, ""), attributes, options, computed: computed,
                                                                                                   options_source: options_source)
          end
        end

        # `validates_with RecordValidator` names a validator class, not an
        # attribute; the attributes, when there are any, come as an option.
        # Rails registers every class the call names, each with the options,
        # and extract_options! reads a trailing braced hash as options too.
        def extract_validates_with(node)
          args = Array(node.arguments&.arguments)
          braced = args.last.is_a?(Prism::HashNode) ? args.pop : nil
          options = declared_options(node)
          braced&.elements&.grep(Prism::AssocNode)&.each { |assoc| options[extract_key(assoc.key)] = value_or_source(assoc.value) }
          args = args.grep_v(Prism::KeywordHashNode)
          attributes = Array(options.delete(:attributes)).map(&:to_s)
          args.each do |arg|
            record(node, "validates_with", attributes, options, validator: value_or_source(arg).to_s)
          end
        end

        def extract_custom_validate(node)
          methods = extract_symbol_args(node)
          options = declared_options(node)

          # Rails registers the block as well as the methods, block first.
          record(node, "custom", [], options, block: block_text(node.block)) if node.block.is_a?(Prism::BlockNode)
          methods.each { |method_name| record(node, "custom", [ method_name ], options) }
        end

        # The block's first statement, which is usually the rule itself.
        def block_text(block)
          first = block.body.is_a?(Prism::StatementsNode) ? block.body.body.first : block.body
          first ? one_line_source(first).truncate(120) : ""
        end

        # The validators `has_secure_password` registers. Rails 7.1 turned the
        # length one into a `validate` block, and the confirmation one went from
        # allow_blank to allow_nil in both 7.2.3 and 8.0.3, so each carries the
        # Rails ranges it holds for and the model tier keeps it by the app's
        # Rails version.
        def extract_secure_password(node)
          return if node.receiver || extract_keyword_options(node)[:validations] == false

          attribute = extract_symbol_args(node).first || :password
          added(node, "has_secure_password", [
                  [ :length, attribute, { maximum: 72 }, [ [ nil, "7.1" ] ] ],
                  [ :confirmation, attribute, { allow_blank: true }, [ [ nil, "7.2.3" ], [ "8.0.0", "8.0.3" ] ] ],
                  [ :confirmation, attribute, { allow_nil: true }, [ [ "7.2.3", "8.0.0" ], [ "8.0.3", nil ] ] ]
                ])
        end

        # Devise's :validatable module, with the options Devise::Models::Validatable
        # declares; the regexp and length range come from the Devise config.
        def extract_devise(node)
          return if node.receiver || !extract_symbol_args(node).include?(:validatable)

          email_changed = { allow_blank: true, if: :devise_will_save_change_to_email? }
          password = { if: :password_required? }
          added(node, "devise :validatable", [
                  [ :presence, :email, { if: :email_required? } ],
                  [ :uniqueness, :email, { case_sensitive: true, **email_changed } ],
                  [ :format, :email, { with: "email_regexp", **email_changed } ],
                  [ :presence, :password, password ], [ :confirmation, :password, password ],
                  [ :length, :password, { minimum: "proc { password_length.min }", maximum: "proc { password_length.max }", allow_blank: true } ]
                ])
        end

        # Rails 7.1's `enum :state, {...}, validate: true` runs `validates_inclusion_of :state, in: keys`,
        # with a hash's options merged in. Keyword values (`enum :state, a: 0, validate: true`) are all values.
        def extract_enum_validate(node)
          name, values, options = node.arguments&.arguments
          return unless node.receiver.nil? && name.is_a?(Prism::SymbolNode) && options.is_a?(Prism::KeywordHashNode)

          validate = options.elements.find { |e| e.is_a?(Prism::AssocNode) && extract_key(e.key) == :validate }&.value
          return unless validate.is_a?(Prism::TrueNode) || validate.is_a?(Prism::HashNode)

          keys = case values
          when Prism::HashNode then values.elements.map { |e| extract_key(e.key).to_s if e.is_a?(Prism::AssocNode) }
          when Prism::ArrayNode then values.elements.map { |e| literal_string(e) }
          end
          inclusion = keys&.all? ? { in: keys } : {}
          added(node, "enum validate: true", [ [ :inclusion, name.unescaped, inclusion.merge(validate.is_a?(Prism::HashNode) ? extract_value(validate) : {}), [ [ "7.1", nil ] ] ] ])
        end

        # `rails` lists the [from, to) Rails ranges a validator holds for, nil
        # for an open end; none means every Rails.
        def added(node, macro, validators)
          validators.each do |kind, attribute, options, rails|
            @results << { kind: kind.to_s, attributes: [ attribute.to_s ], options: options, added_by: macro,
                          rails: rails, location: node.location.start_line,
                          confidence: confidence_for(node), owner: @owner_stack.dup }.compact
          end
        end

        # What the macro's line says, under the options any enclosing
        # `with_options` block merges in.
        def declared_options(node)
          scope_options(receiver_name(node)).merge(extract_keyword_sources(node))
        end

        # The booted tier reads the kind off `validator.kind.to_s`, so a
        # static record spells it the same way or no consumer can compare the
        # two.
        def record(node, kind, attributes, options, validator: nil, computed: nil, options_source: nil, block: nil)
          @results << {
            kind:       kind.to_s,
            attributes: attributes.map(&:to_s),
            block:      block,
            computed_attributes: computed.presence,
            options_source: options_source,
            validator:  validator,
            options:    options,
            location:   node.location.start_line,
            confidence: confidence_for(node),
            owner:      @owner_stack.dup
          }.compact
        end
      end
    end
  end
end
