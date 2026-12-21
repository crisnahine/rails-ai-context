# frozen_string_literal: true

module RailsAiContext
  class Engine < ::Rails::Engine
    # The app's loader would camelize the controller's path with the app's inflections, and an
    # acronym ("AI", "MCP") names a constant the file does not define, so Ruby autoloads it instead.
    initializer "rails_ai_context.controller" do
      Rails.autoloaders.main.ignore(root.join("app/controllers").to_s)
      RailsAiContext.autoload(:McpController, root.join("app/controllers/rails_ai_context/mcp_controller").to_s)
    end

    # The YAML is the base a configure block overrides key by key, so it has
    # to be in place before config/initializers runs.
    initializer "rails_ai_context.config_file", before: :load_config_initializers do |_app|
      RailsAiContext::Configuration.load_config_file!
    end

    # Expose the configuration as Rails.application.config.rails_ai_context. It is
    # set only after config/initializers run, so code that runs before cannot use it.
    # The MCP server is not built here: server.rb builds it for `serve` and the HTTP endpoint.
    initializer "rails_ai_context.setup", after: :load_config_initializers do |_app|
      Rails.application.config.rails_ai_context = RailsAiContext.configuration
    end

    # Auto-mount MCP HTTP middleware when configured
    # Must run after config/initializers so a user's
    # `config.auto_mount = true` is visible when the mount decision is made;
    # the middleware stack is built later in the boot finisher, so adding to
    # it here still takes effect.
    #
    # Placed straight after ActionDispatch::Callbacks, which every Rails
    # version this gem supports puts in the stack, so the app's executor,
    # code reloader and logging still wrap each MCP request. At the end of
    # the stack it sat behind ActiveRecord::Migration::CheckPending, which
    # answers every request with the pending-migration page in development -
    # the read-only tools that would report the migration were unreachable
    # exactly when they mattered. Active Record puts CheckPending after
    # Callbacks too, and an app's own operations run after the frameworks',
    # so this lands in front of it.
    initializer "rails_ai_context.middleware", after: :load_config_initializers do |app|
      if RailsAiContext.configuration.auto_mount
        require_relative "middleware"
        app.middleware.insert_after ActionDispatch::Callbacks, RailsAiContext::Middleware
      end
    end

    # Register Rake tasks
    rake_tasks do
      load File.expand_path("tasks/rails_ai_context.rake", __dir__)
    end

    # Register generators
    generators do
      require_relative "../generators/rails_ai_context/install/install_generator"
    end
  end
end
