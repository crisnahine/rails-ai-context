# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::GetComponentCatalog do
  describe ".call" do
    let(:component_data) do
      {
        components: [
          {
            name: "AlertComponent", type: :view_component,
            file: "app/components/alert_component.rb",
            props: [ { name: "type", default: ":info" }, { name: "dismissible", default: "false" } ],
            slots: [ { name: "icon", type: :one }, { name: "actions", type: :many } ],
            sidecar_assets: [ "alert_component.html.erb" ]
          },
          {
            name: "CardComponent", type: :view_component,
            file: "app/components/card_component.rb",
            props: [ { name: "variant", default: ":default" } ],
            slots: [ { name: "header", type: :one }, { name: "footer", type: :one }, { name: "badges", type: :many } ],
            sidecar_assets: [ "card_component.html.erb" ]
          }
        ],
        summary: { total: 2, view_component: 2, phlex: 0, with_slots: 2, with_previews: 0 }
      }
    end

    before do
      allow(described_class).to receive(:cached_context).and_return({ components: component_data })
    end

    it "returns summary detail level" do
      response = described_class.call(detail: "summary")
      text = response.content.first[:text]
      expect(text).to include("AlertComponent")
      expect(text).to include("CardComponent")
      expect(text).to include("2 slots")
    end

    # "559 components (403 ViewComponent, 0 Phlex)" leaves 156 in no bucket
    # and reads as an arithmetic error.
    it "names the components it could not place, so the header adds up" do
      component_data[:summary] = { total: 3, view_component: 2, phlex: 0, unclassified: 1,
                                   with_slots: 2, with_previews: 0 }

      text = described_class.call(detail: "summary").content.first[:text]

      expect(text).to include("**Total:** 3 components (2 ViewComponent, 0 Phlex, 1 of no known base class)")
    end

    it "leaves the remainder out of the header when every component is placed" do
      text = described_class.call(detail: "summary").content.first[:text]

      expect(text).to include("**Total:** 2 components (2 ViewComponent, 0 Phlex)")
    end

    # One short name under three namespaces is a question, not a resolution:
    # answering with the first in sorted order gave one component's props for
    # another's.
    context "when a short name names more than one component" do
      before do
        component_data[:components] = [
          { name: "Activities::ItemComponent", type: :view_component,
            file: "app/components/activities/item_component.rb", props: [], slots: [] },
          { name: "Admin::Enumerations::ItemComponent", type: :view_component,
            file: "app/components/admin/enumerations/item_component.rb", props: [], slots: [] }
        ]
      end

      it "lists them and asks for the full name" do
        text = described_class.call(component: "ItemComponent").content.first[:text]

        expect(text).to include("Component 'ItemComponent' names 2 components:")
        expect(text).to include("**Activities::ItemComponent** (`app/components/activities/item_component.rb`)")
        expect(text).to include("**Admin::Enumerations::ItemComponent**")
        expect(text).to include("Activities::ItemComponent`")
      end

      it "answers the one asked for by its full name" do
        text = described_class.call(component: "Admin::Enumerations::ItemComponent").content.first[:text]

        expect(text).to include("# Admin::Enumerations::ItemComponent")
        expect(text).not_to include("names 2 components")
      end
    end

    it "finds a namespaced component by the name without its namespace" do
      component_data[:components][0][:name] = "Admin::Flash::AlertComponent"

      text = described_class.call(component: "alert").content.first[:text]

      expect(text).to include("# Admin::Flash::AlertComponent")
    end

    it "names the base components apart from the catalog" do
      component_data[:bases] = [ { name: "Wizard::BaseComponent", type: :view_component,
                                   file: "app/components/wizard/base_component.rb", props: [], slots: [] } ]

      text = described_class.call(detail: "summary").content.first[:text]
      expect(text).to include("_Base classes not counted as components: Wizard::BaseComponent.")

      base = described_class.call(component: "Wizard::BaseComponent").content.first[:text]
      expect(base).to include("# Wizard::BaseComponent")
    end

    it "returns standard detail with props and slots" do
      response = described_class.call(detail: "standard")
      text = response.content.first[:text]
      expect(text).to include("Props")
      expect(text).to include("type")
      expect(text).to include("Slots")
      expect(text).to include("icon")
    end

    context "with enum values on props" do
      let(:component_data) do
        {
          components: [
            {
              name: "ButtonComponent", type: :phlex,
              file: "app/components/button_component.rb",
              props: [
                { name: "variant", default: ":primary", values: %w[primary secondary ghost destructive] },
                { name: "size", default: ":md", values: %w[sm md lg] },
                { name: "icon", default: "false" }
              ],
              slots: []
            }
          ],
          summary: { total: 1, view_component: 0, phlex: 1, with_slots: 0, with_previews: 0 }
        }
      end

      it "renders valid values for props with enums" do
        response = described_class.call(component: "button")
        text = response.content.first[:text]
        expect(text).to include("values: primary, secondary, ghost, destructive")
        expect(text).to include("values: sm, md, lg")
      end

      it "does not render values for props without enums" do
        response = described_class.call(component: "button")
        text = response.content.first[:text]
        icon_line = text.lines.find { |l| l.include?("`icon`") }
        expect(icon_line).not_to include("values:")
      end
    end

    it "filters by component name" do
      response = described_class.call(component: "alert")
      text = response.content.first[:text]
      expect(text).to include("AlertComponent")
      expect(text).not_to include("CardComponent")
    end

    it "returns not-found for unknown component" do
      response = described_class.call(component: "nonexistent")
      text = response.content.first[:text]
      expect(text).to include("not found")
    end

    it "generates usage examples for one component" do
      response = described_class.call(component: "alert")
      text = response.content.first[:text]
      expect(text).to include("Usage")
      expect(text).to include("render")
    end

    # docs/RECIPES.md promised usage examples and sidecar assets from "standard", which only "full" gives.
    it "gives what each catalog call in docs/RECIPES.md says it gives" do
      recipes = File.read(File.expand_path("../../../../docs/RECIPES.md", __dir__))
      calls = recipes.scan(/rails_get_component_catalog\(detail: "(\w+)"\)\n# \S+ (.+)/)
      expect(calls).not_to be_empty

      calls.each do |detail, promise|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text).to include("**Usage:**") if promise.include?("usage")
        expect(text).to include("**Sidecar assets:**") if promise.include?("sidecar")
      end
    end

    # One component is always shown in full; the detail schema has to say so, or
    # an agent asking for a summary of one component is told it gets names only.
    it "says in the detail schema that one component is always shown in full" do
      description = described_class.input_schema.to_h.dig(:properties, :detail, :description)
      expect(description).to include("Ignored when a component is given")

      text = described_class.call(component: "alert", detail: "summary").content.first[:text]
      expect(text).to include("**Usage:**")
      expect(text).to include("**Sidecar assets:**")
    end

    it "sets one item of a renders_many slot with the singular setter, as view_component defines it" do
      text = described_class.call(component: "card").content.first[:text]

      expect(text).to include("<% c.with_badge do %>item<% end %>")
      expect(text).not_to include("c.with_badges do")
      expect(text).to include("<% c.with_header do %>content<% end %>")
    end

    it "sets a polymorphic slot through its per-type setters" do
      component_data[:components][1][:slots] = [ { name: "entries", type: :many, setters: %w[entry_image entry_text] } ]
      text = described_class.call(component: "card").content.first[:text]

      expect(text).to include("<% c.with_entry_image do %>item<% end %>\n  <% c.with_entry_text do %>item<% end %>")
      expect(text).not_to include("c.with_entry do")
    end

    # A Phlex slot is a plain method taking a block: with_header is a ViewComponent
    # setter, and calling it on a Phlex component raises NoMethodError.
    it "calls a Phlex slot by its own method name" do
      component_data[:components][1].merge!(type: :phlex, slots: [ { name: "header", type: :phlex_slot } ])
      text = described_class.call(component: "card").content.first[:text]

      expect(text).to include("<% c.header do %>content<% end %>")
      expect(text).not_to include("c.with_header")
    end

    context "no-props no-slots component" do
      let(:component_data) do
        {
          components: [
            {
              name: "DividerComponent", type: :view_component,
              file: "app/components/divider_component.rb",
              props: [], slots: [],
              sidecar_assets: [ "divider_component.html.erb" ]
            }
          ],
          summary: { total: 1, view_component: 1, phlex: 0, with_slots: 0, with_previews: 0 }
        }
      end

      it "generates inline render without block" do
        response = described_class.call(component: "divider")
        text = response.content.first[:text]
        expect(text).to include("<%= render DividerComponent.new %>")
        expect(text).not_to include("do %>")
      end
    end

    context "props-only component (no slots)" do
      let(:component_data) do
        {
          components: [
            {
              name: "BadgeComponent", type: :view_component,
              file: "app/components/badge_component.rb",
              props: [ { name: "label", default: nil }, { name: "color", default: ":gray" } ],
              slots: [],
              sidecar_assets: [ "badge_component.html.erb" ]
            }
          ],
          summary: { total: 1, view_component: 1, phlex: 0, with_slots: 0, with_previews: 0 }
        }
      end

      it "generates render with args and block for optional content" do
        response = described_class.call(component: "badge")
        text = response.content.first[:text]
        expect(text).to include("render BadgeComponent.new(label: value, color: :gray)")
        expect(text).to include("do %>")
      end
    end

    # `def initialize(user, size = :md, **html_options)` takes user and size by
    # position; written as keywords the copied call raises ArgumentError.
    context "component with positional params and a **rest" do
      before do
        component_data[:components] = [
          { name: "UserComponent", type: :view_component, file: "app/components/user_component.rb",
            props: [ { name: "user", positional: true }, { name: "size", positional: true, default: ":md" },
                     { name: "theme", default: ":light" }, { name: "html_options", splat: true } ],
            slots: [] }
        ]
      end

      it "passes positional params by position and leaves the **rest out of the usage example" do
        text = described_class.call(component: "user").content.first[:text]

        expect(text).to include("render UserComponent.new(value, :md, theme: :light) do %>")
        expect(text).to include("  - `user` (positional)")
        expect(text).to include("  - `**html_options`")
      end
    end

    context "when the app is API-only" do
      around do |example|
        Dir.mktmpdir("api-no-components") do |dir|
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          components: { components: [] }
        )
      end

      it "reports API-only apps as not applicable instead of an empty listing" do
        response = described_class.call
        text = response.content.first[:text]
        expect(text).to include("Not applicable")
        expect(text).to include("API-only")
      end
    end
  end
end
