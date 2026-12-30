# frozen_string_literal: true

require "test_helper"

class MiddlewareTest < Minitest::Test
  INNER = ->(env) { [200, {}, [env["ipwho.info"].error.to_s]] }

  def setup
    @reported = []
  end

  def middleware(api = FakeApi.new, **options)
    Ipwho::Middleware.new(INNER, api_key: "test-key", transport: api,
                                 on_error: ->(error) { @reported << error.code }, **options)
  end

  def call(app, peer, headers = {})
    env = Rack::MockRequest.env_for("/", { "REMOTE_ADDR" => peer }.merge(headers))
    status, _, body = app.call(env)
    assert_equal 200, status
    [body.join, env["ipwho.info"]]
  end

  def test_client_ip_and_skip
    api = FakeApi.new
    app = middleware(api, client_ip: ->(request) { request.get_header("HTTP_CF_CONNECTING_IP") },
                          skip: ->(request) { request.path == "/healthz" })
    _, info = call(app, "91.0.0.1", "HTTP_CF_CONNECTING_IP" => "91.0.0.9")
    assert_equal "91.0.0.9", info.ip
    error, = call(app, "91.0.0.1", "PATH_INFO" => "/healthz")
    assert_equal "skipped", error
    assert_equal 1, api.calls.size
  end

  def test_extra_forwarding_headers_do_not_raise_or_hide_the_visitor
    app = ActionDispatch::RemoteIp.new(middleware)
    [{ "HTTP_CLIENT_IP" => "8.8.4.4" }, { "HTTP_FORWARDED" => "for=8.8.4.4" }].each do |extra|
      error, info = call(app, "10.0.0.5", extra.merge("HTTP_X_FORWARDED_FOR" => "91.0.0.1"))
      assert_equal ["", "91.0.0.1"], [error, info.ip], extra.inspect
    end
    _, info = call(app, "10.0.0.5", "HTTP_FORWARDED" => "for=91.0.0.7", "HTTP_CLIENT_IP" => "8.8.4.4")
    refute_equal "8.8.4.4", info.ip
    expected = %w[several_forwarding_headers]
    expected += %w[forwarded_header_not_read no_public_ip] unless reads_forwarded?
    assert_equal expected, @reported
  end

  def reads_forwarded? = ActionPack.version >= Gem::Version.new("8.1")

  def test_warns_once_about_a_forwarded_header_rails_does_not_read
    app = middleware
    2.times { call(app, "10.0.0.5", "HTTP_FORWARDED" => "for=91.0.0.7") }
    assert_equal(reads_forwarded? ? [] : ["forwarded_header_not_read"], @reported - ["no_public_ip"])
  end

  def test_warns_once_when_a_forwarded_request_has_no_public_address
    app = middleware
    call(app, "127.0.0.1") # local development: nothing forwarded, nothing to say
    assert_empty @reported
    call(app, "10.0.0.5", "HTTP_X_FORWARDED_FOR" => "10.0.0.1")
    call(app, "10.0.0.5", "HTTP_X_FORWARDED_FOR" => "10.0.0.2")
    assert_equal ["no_public_ip"], @reported
  end

  def test_warns_once_when_a_forwarded_header_is_ignored
    app = middleware
    call(app, "91.0.0.2", "HTTP_X_FORWARDED_FOR" => "8.8.4.4")
    call(app, "91.0.0.3", "HTTP_X_FORWARDED_FOR" => "8.8.4.4")
    assert_equal ["untrusted_forwarded_header"], @reported
  end

  def test_without_a_key_it_boots_and_private_addresses_work
    app = Ipwho::Middleware.new(INNER)
    error, = call(app, "127.0.0.1") # what an app's own tests send
    assert_equal "no_public_ip", error
    raised = assert_raises(Ipwho::ConfigurationError) { call(app, "91.0.0.1") }
    assert_match "IPWHO_API_KEY", raised.message
  end

  def test_the_key_can_come_from_the_environment
    ENV["IPWHO_API_KEY"] = " env-key "
    api = FakeApi.new
    call(Ipwho::Middleware.new(INNER, transport: api), "91.0.0.1")
    assert_equal "env-key", api.calls.first[:headers]["X-API-Key"]
  ensure
    ENV.delete("IPWHO_API_KEY")
  end

  def test_setup_mistakes_fail_at_start
    [
      { api_key: 123 }, { api_key: "a\nb" }, { timeout: "1.5" }, { timeout: 0 }, { timeout: Float::NAN },
      { cache_ttl: "50" }, { cache_ttl: -1 }, { max_entries: 0 }, { max_entries: 1.5 },
      { on_error: "log" }, { transport: "http" }, { client_ip: "x-real-ip" }, { skip: true }
    ].each do |options|
      assert_raises(Ipwho::ConfigurationError, options.inspect) { Ipwho::Middleware.new(INNER, **options) }
    end
    assert_raises(ArgumentError) { Ipwho::Middleware.new(INNER, timeout_ms: 1500) }
    Ipwho::Middleware.new(INNER, timeout: 2.seconds, cache_ttl: 1.day)
  end

  def test_the_key_cannot_be_read_from_the_middleware
    app = Ipwho::Middleware.new(INNER, api_key: "secret-key-123")
    refute_includes app.inspect, "secret-key-123"
    refute_includes app.instance_variable_get(:@client).inspect, "secret-key-123"
  end
end
