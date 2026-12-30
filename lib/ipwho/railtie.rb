# frozen_string_literal: true

# Registered as the gem is required, so that a controller defined before the app
# is initialized (in a one-file app) has the methods too.
ActiveSupport.on_load(:action_dispatch_request) { include Ipwho::RequestMethods }
ActiveSupport.on_load(:action_controller) { include Ipwho::Controller }

module Ipwho
  # Adds the middleware to a Rails app.
  class Railtie < ::Rails::Railtie
    config.ipwho = ActiveSupport::OrderedOptions.new

    # After config/initializers, so that settings made there count.
    initializer "ipwho.middleware", after: :load_config_initializers do |app|
      options = app.config.ipwho.to_h.dup
      add = options.delete(:middleware)
      app.middleware.use(Ipwho::Middleware, **options) unless add == false
    end
  end
end
