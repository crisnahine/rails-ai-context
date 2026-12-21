# frozen_string_literal: true

module RailsAiContext
  module Serializers
    # Generates .github/instructions/*.instructions.md files with applyTo frontmatter
    # for GitHub Copilot path-specific instructions.
    class CopilotInstructionsSerializer < Base
      TOOLS = [ :copilot ].freeze

      include StackOverviewHelper

      RULE_FILES = {
        "rails-context.instructions.md" => {
          renderer: :overview_rule, reason: :overview_reason, name: "Rails Project Overview",
          scope: RuleScope.always("Rails version, database, models, routes, gems, architecture patterns")
        },
        "rails-models.instructions.md" => {
          renderer: :models_listing, reason: "no models", name: "Rails Models Reference",
          scope: RuleScope.paths("app/models/**/*.rb", description: "ActiveRecord models - associations, validations, scopes, enums")
        },
        "rails-controllers.instructions.md" => {
          renderer: :controllers_listing, reason: "no controllers", name: "Rails Controllers Reference",
          scope: RuleScope.paths("app/controllers/**/*.rb", description: "Controllers - actions, filters, strong parameters")
        },
        # Code review reads only copilot-instructions.md.
        "rails-mcp-tools.instructions.md" => {
          renderer: :guide_unless_rooted, reason: :overview_reason, name: :tools_name,
          scope: :tools_scope, exclude_agent: "code-review", kind: :root
        }
      }.freeze

      # @param output_dir [String] Rails root path
      # @return [Hash] { written:, skipped:, removed:, trimmed: [paths], not_applicable: { path => reason } }
      def call(output_dir)
        write_rule_table(File.join(output_dir, Install::AiTool.find(:copilot).rules_dir), RULE_FILES, root: output_dir, tool: :copilot)
      end

      private


      def tools_name
        "Rails #{mode_label} Tools"
      end

      def tools_scope
        RuleScope.always("#{count_phrase(tool_count, "introspection tool")} - schema, models, routes, controllers, search, testing, validation")
      end
    end
  end
end
