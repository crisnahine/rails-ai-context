# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # Each call of one of `names` with a block, with whether the branches around it run in the environment
      # `env`: true, false, or nil when a condition is not one on Rails.env this can read.
      class PolicyBlockListener < BaseListener
        include BranchConditions

        def initialize(names: [], env: RailsAiContext.environment_name)
          super()
          @names = names.to_set
          @env = env.to_s
          @case_of = {}.compare_by_identity
        end

        def on_case_node_enter(node)
          node.conditions.each { |branch| @case_of[branch] = node }
          @case_of[node.else_clause] = node if node.else_clause
          super
        end

        def on_call_node_enter(node)
          return unless node.block && @names.include?(node.name)

          holds = branch_conditions.reduce(true) { |all, branch| both(all, branch_holds(branch)) }
          record = { call: node, holds: holds }
          record[:condition] = current_condition if holds.nil?
          @results << record
        end

        private

        def branch_holds(branch)
          node = branch[:node]
          case node
          when Prism::IfNode then branch[:negated] ? negate(truth(node.predicate)) : truth(node.predicate)
          when Prism::UnlessNode then branch[:negated] ? truth(node.predicate) : negate(truth(node.predicate))
          when Prism::AndNode then truth(node.left)
          when Prism::OrNode then negate(truth(node.left))
          when Prism::WhenNode then arm_matches(@case_of[node], node)
          when Prism::ElseNode
            case_node = @case_of[node]
            negate(case_node.conditions.reduce(false) { |any, arm| either(any, arm_matches(case_node, arm)) })
          end
        end

        # `case Rails.env when "production"` compares with ===, which for a String is ==.
        def arm_matches(case_node, arm)
          arm.conditions.reduce(false) do |any, condition|
            either(any, case_node.predicate ? equal(case_node.predicate, condition) : truth(condition))
          end
        end

        def truth(node)
          case node
          when Prism::ParenthesesNode
            body = node.body
            body.is_a?(Prism::StatementsNode) && body.body.size == 1 ? truth(body.body.first) : nil
          when Prism::AndNode then both(truth(node.left), truth(node.right))
          when Prism::OrNode then either(truth(node.left), truth(node.right))
          when Prism::CallNode then call_truth(node)
          end
        end

        def call_truth(node)
          args = node.arguments&.arguments || []
          case node.name
          when :! then args.empty? ? negate(truth(node.receiver)) : nil
          when :==, :eql? then args.size == 1 ? equal(node.receiver, args.first) : nil
          when :!= then args.size == 1 ? negate(equal(node.receiver, args.first)) : nil
          when :in? then args.size == 1 ? member(node.receiver, args.first) : nil
          when :include? then args.size == 1 ? member(args.first, node.receiver) : nil
          else env_predicate(node) if args.empty? && rails_env?(node.receiver)
          end
        end

        # Rails.env is an ActiveSupport::EnvironmentInquirer: the names it defines (`local?` from Rails 7.1)
        # are its own methods, String's own predicates are not about the name, and any other `name?` compares it.
        def env_predicate(node)
          name = node.name.to_s
          return nil unless name.end_with?("?") && node.block.nil?
          return nil if String.public_method_defined?(name)
          return ActiveSupport::EnvironmentInquirer.new(@env).public_send(name) if ActiveSupport::EnvironmentInquirer.public_method_defined?(name)

          @env == name.delete_suffix("?")
        end

        def equal(left, right)
          a = value(left)
          b = value(right)
          a.nil? || b.nil? ? nil : a == b
        end

        def member(item, list)
          return nil unless list.is_a?(Prism::ArrayNode)

          found = value(item)
          values = list.elements.map { |element| value(element) }
          return nil if found.nil? || values.include?(nil)

          values.include?(found)
        end

        # Rails.env as the name it holds, and the string and symbol literals compared with it.
        def value(node)
          case node
          when Prism::StringNode then node.unescaped
          when Prism::SymbolNode then node.unescaped.to_sym
          when Prism::CallNode
            if rails_env?(node) then @env
            elsif node.name == :to_s && rails_env?(node.receiver) && node.arguments.nil? then @env
            elsif node.name == :to_sym && rails_env?(node.receiver) && node.arguments.nil? then @env.to_sym
            end
          end
        end

        def rails_env?(node)
          return false unless node.is_a?(Prism::CallNode) && node.name == :env && node.arguments.nil? && node.block.nil?

          receiver = node.receiver
          (receiver.is_a?(Prism::ConstantReadNode) && receiver.name == :Rails) ||
            (receiver.is_a?(Prism::ConstantPathNode) && receiver.parent.nil? && receiver.name == :Rails)
        end

        def both(left, right)
          return false if left == false || right == false

          left && right
        end

        def either(left, right)
          return true if left == true || right == true

          left.nil? || right.nil? ? nil : false
        end

        def negate(value)
          value.nil? ? nil : !value
        end
      end
    end
  end
end
