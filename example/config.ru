# frozen_string_literal: true

# A one-file Rails app with the gem. From the repository root:
#
#   IPWHO_API_KEY=your-key bundle exec rackup example/config.ru
#   curl -H 'X-Forwarded-For: 91.0.0.1' http://localhost:9292/
#
# The header above counts because the request comes from this machine, which
# Rails treats as a trusted proxy.
require "logger"
require "rails"
require "action_controller/railtie"
require "ipwho-rails"

class Example < Rails::Application
  config.load_defaults Rails::VERSION::STRING.to_f
  config.eager_load = false
  config.secret_key_base = "only-for-this-example"
  config.hosts.clear
  config.logger = Logger.new($stdout)
  config.ipwho.skip = ->(request) { request.path == "/favicon.ico" }
end

class HomeController < ActionController::Base
  def index = render(json: request.ipwho)
end

# Refused for the listed countries.
class ShopController < ActionController::Base
  block_countries(*ENV.fetch("BLOCKED_COUNTRIES", "AQ").split(","))

  def index = render(plain: "Shop open. Prices in #{ipwho.currency || "USD"}.\n")
end

# Only for Australia and New Zealand, and refused when the country is unknown.
class AnzController < ActionController::Base
  allow_countries "AU", "NZ", unknown: :block

  def index = render(plain: "Kia ora, and g'day.\n")
end

Example.initialize!

Example.routes.draw do
  root "home#index"
  get "/shop" => "shop#index"
  get "/anz" => "anz#index"
end

run Example
