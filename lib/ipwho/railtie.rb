# frozen_string_literal: true

module Ipwho
  # Adds the middleware, request.ipwho and the controller methods to a Rails app.
  class Railtie < ::Rails::Railtie
    config.ipwho = ActiveSupport::OrderedOptions.new

    initializer "ipwho.helpers" do
      ActiveSupport.on_load(:action_dispatch_request) { include Ipwho::RequestMethods }
      ActiveSupport.on_load(:action_controller) { include Ipwho::Controller }
    end

    # After config/initializers, so that settings made there count.
    initializer "ipwho.middleware", after: :load_config_initializers do |app|
      options = app.config.ipwho.to_h.dup
      add = options.delete(:middleware)
      app.middleware.use(Ipwho::Middleware, **options) unless add == false
    end
  end
end
