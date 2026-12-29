# frozen_string_literal: true

# A real Rails app, with a stand-in for the API. No key, no network.
ENV["RAILS_ENV"] = "test"
ENV.delete("IPWHO_API_KEY")

require "logger"
require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "ipwho-rails"
require "minitest/autorun"
require "rack/mock"
require "stringio"

# A reply captured from GET /ip/91.0.0.1?get=geoLocation,timezone,currency,security
GERMANY = File.read(File.join(__dir__, "reply-91.0.0.1.json"), encoding: "UTF-8")

# Stands in for the API. The block gets (uri, call number) and returns
# [status, body]; bodies are binary, as Net::HTTP gives them.
class FakeApi
  attr_reader :calls

  def initialize(&reply)
    @reply = reply || ->(*) { [200, GERMANY.b] }
    @calls = []
    @mutex = Mutex.new
  end

  def call(uri, headers, timeout)
    number = @mutex.synchronize do
      @calls << { url: uri.to_s, headers: headers, timeout: timeout }
      @calls.size
    end
    @reply.call(uri, number)
  end
end

APP_API = FakeApi.new
# What Rails logs as an error, shown when a request in a test fails.
APP_LOG = StringIO.new

class DummyApp < Rails::Application
  config.root = File.join(__dir__, "dummy")
  config.load_defaults Rails::VERSION::STRING.to_f
  config.eager_load = false
  config.secret_key_base = "0" * 64
  config.hosts.clear
  config.logger = Logger.new(APP_LOG)
  config.log_level = :error
  config.action_dispatch.show_exceptions = :all
  config.consider_all_requests_local = false
  # A CDN that connects from public addresses, as the README shows it.
  config.action_dispatch.trusted_proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES + [IPAddr.new("91.9.9.0/24")]
  config.ipwho.api_key = "test-key"
  config.ipwho.transport = APP_API
  config.ipwho.on_error = ->(_) {}
end

DummyApp.initialize!

class PagesController < ActionController::Base
  def home = render(json: { ipwho: request.ipwho, remote_ip: rails_remote_ip })

  def view = render(inline: "<%= ipwho.country_code %> <%= ipwho.eu? %>")

  def socket = render(plain: "secret")
  block_countries "DE", only: :socket

  private

  def rails_remote_ip
    request.remote_ip
  rescue ActionDispatch::RemoteIp::IpSpoofAttackError
    "refused"
  end
end

class ShopController < ActionController::Base
  block_countries "DE", only: :index

  def index = render(plain: "secret")

  def help = render(plain: "help")
end

class LegalController < ActionController::Base
  block_countries "de", status: :unavailable_for_legal_reasons

  def index = render(plain: "secret")
end

class OtherController < ActionController::Base
  block_countries "FR"

  def index = render(plain: "secret")
end

class RedirectController < ActionController::Base
  block_countries "DE", with: -> { redirect_to "/" }

  def index = render(plain: "secret")
end

class SilentController < ActionController::Base
  block_countries "DE", with: -> {}

  def index = render(plain: "secret")
end

# A streaming controller that gives the server time to send the headers as soon
# as they are committed.
class StreamingController < ActionController::Base
  include ActionController::Live

  def response_body=(body)
    super
    sleep 0.1
  end
end

class LiveController < StreamingController
  block_countries "DE"

  def index
    response.stream.write("secret")
  ensure
    response.stream.close
  end
end

class LiveOwnRefusalController < StreamingController
  block_countries "DE", with: -> { render plain: "not here", status: 451 }

  def index = render(plain: "secret")
end

class CachedController < ActionController::Base
  before_action { expires_in 1.hour, public: true }
  block_countries "DE"

  def index = render(plain: "secret")
end

class CachedRefusalController < ActionController::Base
  block_countries "DE", with: lambda {
    expires_in 1.hour, public: true
    render plain: "not here", status: 403
  }

  def index = render(plain: "secret")
end

class BrokenController < ActionController::Base
  block_countries "DE", with: -> { raise "view missing" }

  def index = render(plain: "secret")
end

class EuController < ActionController::Base
  allow_countries "DE", "FR"

  def index = render(plain: "secret")
end

class AuController < ActionController::Base
  allow_countries "AU"

  def index = render(plain: "secret")
end

class StrictController < ActionController::Base
  block_countries "AU", unknown: :block

  def index = render(plain: "secret")
end

class ApiController < ActionController::API
  block_countries "DE"

  def index = render(plain: "secret")
end

# An app with its own filter that answers first, as a sign-in check does.
class SignInController < ActionController::Base
  before_action { redirect_to "/" }
end

class LateRuleController < SignInController
  block_countries "DE"

  def index = render(plain: "secret")
end

class FirstRuleController < SignInController
  block_countries "DE", prepend: true

  def index = render(plain: "secret")
end

module Helpers
  def client(api = FakeApi.new, **options)
    Ipwho::Client.new(api_key: "test-key", transport: api, on_error: ->(_) {}, **options)
  end

  def get(path, peer: "91.0.0.1", headers: {})
    Rack::MockRequest.new(Rails.application).get("/", { "PATH_INFO" => path, "REMOTE_ADDR" => peer }.merge(headers))
  end
end

Minitest::Test.include(Helpers)
