# frozen_string_literal: true

require "test_helper"

class RailsAppTest < Minitest::Test
  def seen(peer, headers = {})
    response = get("/", peer: peer, headers: headers)
    assert_equal 200, response.status, "#{headers} from #{peer}: #{APP_LOG.string.lines.first(30).join}"
    JSON.parse(response.body)
  end

  def test_request_ipwho_holds_what_is_known_about_the_visitor
    info = seen("91.0.0.1")["ipwho"]
    assert_equal ["91.0.0.1", "DE", "Germany", "EUR", "Europe/Berlin", nil],
                 info.values_at("ip", "country_code", "country", "currency", "timezone", "error")
    assert_equal [true, false, false], info.values_at("eu", "vpn", "tor")
    assert_equal "40211", info.dig("data", "geoLocation", "postal_Code") # the API's own key names
    refute info.dig("data", "timezone").key?("current_time")
  end

  def test_views_can_use_ipwho
    assert_equal "DE true", get("/view").body
  end

  def test_settings_in_config_initializers_count
    before = APP_API.calls.size
    response = get("/up", peer: "91.0.0.201")
    assert_equal "skipped", JSON.parse(response.body).dig("ipwho", "error")
    assert_equal before, APP_API.calls.size
  end

  def test_with_no_proxy_a_visitor_cannot_pick_their_address
    { "HTTP_X_FORWARDED_FOR" => "8.8.4.4", "HTTP_CLIENT_IP" => "8.8.4.4",
      "HTTP_FORWARDED" => "for=8.8.4.4", "HTTP_X_REAL_IP" => "8.8.4.4" }.each do |header, value|
      assert_equal "91.0.0.2", seen("91.0.0.2", header => value).dig("ipwho", "ip"), header
    end
    # Rails' own remote_ip does take the visitor's word here, which is why the
    # middleware does not ask it for a connection from a public address.
    assert_equal "8.8.4.4", seen("91.0.0.2", "HTTP_X_FORWARDED_FOR" => "8.8.4.4")["remote_ip"]
  end

  def test_behind_a_trusted_proxy_rails_remote_ip_is_used
    [
      ["10.0.0.5", "8.8.4.4, 91.0.0.1", "91.0.0.1"], # what the visitor wrote is on the left
      ["127.0.0.1", "91.0.0.3", "91.0.0.3"],
      ["::ffff:10.0.0.5", "91.0.0.4", "91.0.0.4"],
      ["91.9.9.9", "91.0.0.5", "91.0.0.5"], # the CDN named in trusted_proxies
      ["10.0.0.5", "91.0.0.6, 91.9.9.9", "91.0.0.6"]
    ].each do |peer, forwarded, expected|
      info = seen(peer, "HTTP_X_FORWARDED_FOR" => forwarded)["ipwho"]
      assert_equal expected, info["ip"], "#{forwarded} from #{peer}"
    end
    assert_equal "no_public_ip", seen("10.0.0.5").dig("ipwho", "error")
  end

  def test_behind_a_proxy_a_visitors_extra_headers_change_nothing
    [
      { "HTTP_FORWARDED" => "for=8.8.4.4" },
      { "HTTP_FORWARDED" => "for=10.0.0.9" },
      { "HTTP_CLIENT_IP" => "8.8.4.4" },
      { "HTTP_FORWARDED" => "for=8.8.4.4", "HTTP_CLIENT_IP" => "8.8.4.4" }
    ].each do |extra|
      info = seen("10.0.0.5", extra.merge("HTTP_X_FORWARDED_FOR" => "91.0.0.1"))["ipwho"]
      assert_equal ["91.0.0.1", nil], [info["ip"], info["error"]], extra.inspect
    end
    # Said in the README: Rails itself refuses headers that disagree.
    headers = { "HTTP_X_FORWARDED_FOR" => "91.0.0.1", "HTTP_CLIENT_IP" => "8.8.4.4" }
    assert_equal "refused", seen("10.0.0.5", headers)["remote_ip"]
  end

  def test_block_countries
    response = get("/shop")
    assert_equal 403, response.status
    assert_equal "private, no-store", response["Cache-Control"]
    assert_equal Ipwho::Rule::MESSAGE, response.body
    assert_equal "help", get("/shop/help").body # only: :index
    assert_equal 451, get("/legal").status
    assert_equal "secret", get("/other").body
    assert_equal 403, get("/api").status # ActionController::API
  end

  def test_your_own_refusal
    response = get("/redirect")
    assert_equal 302, response.status
    assert_equal "private, no-store", response["Cache-Control"]
    # One that sends nothing gets the default refusal, not the page.
    response = get("/silent")
    assert_equal [403, Ipwho::Rule::MESSAGE], [response.status, response.body]
    # One that fails must not let the visitor through.
    response = get("/broken")
    assert_equal 500, response.status
    refute_includes response.body, "secret"
  end

  def test_a_live_controllers_refusal_is_private_before_it_is_sent
    { "/live" => 403, "/live-redirect" => 302 }.each do |path, status|
      response = get(path)
      assert_equal [status, "private, no-store"], [response.status, response["Cache-Control"]], path
      refute_includes response.body, "secret"
    end
    assert_equal "secret", get("/live", peer: "10.0.0.1").body
  end

  def test_a_refusal_is_private_even_where_caching_was_asked_for
    ["/cached", "/cached-refusal"].each do |path|
      response = get(path)
      assert_equal [403, "private, no-store"], [response.status, response["Cache-Control"]], path
    end
  end

  def test_an_entry_with_a_port_is_read_not_dropped
    [
      ["8.8.4.4, 91.0.0.1:5555", "91.0.0.1"],
      ["8.8.4.4, [2a02:8100::7]:443", "2a02:8100::7"],
      ["8.8.4.4, 91.0.0.2, 91.9.9.9:443", "91.0.0.2"] # the CDN, with a port
    ].each do |forwarded, expected|
      assert_equal expected, seen("10.0.0.5", "HTTP_X_FORWARDED_FOR" => forwarded).dig("ipwho", "ip"), forwarded
    end
    # With a second kind of header too.
    headers = { "HTTP_X_FORWARDED_FOR" => "8.8.4.4, 91.0.0.3:5555", "HTTP_CLIENT_IP" => "8.8.4.4" }
    assert_equal "91.0.0.3", seen("10.0.0.5", headers).dig("ipwho", "ip")
  end

  def test_an_entry_that_is_not_an_address_means_unknown_not_the_one_before_it
    ["8.8.4.4, unknown", "8.8.4.4, 91.0.0.1:", "8.8.4.4, unknown, 10.0.0.2", "8.8.4.4, 91.0.0.0/8"].each do |forwarded|
      info = seen("10.0.0.5", "HTTP_X_FORWARDED_FOR" => forwarded)["ipwho"]
      assert_equal [nil, "no_public_ip"], [info["ip"], info["error"]], forwarded
    end
  end

  def test_the_forwarded_header_where_rails_reads_it
    reads = ActionPack.version >= Gem::Version.new("8.1")
    { 'for=8.8.4.4, for="91.0.0.1:5555"' => "91.0.0.1", "for=8.8.4.4, for=unknown" => nil,
      "for=91.0.0.2;proto=https" => "91.0.0.2" }.each do |value, expected|
      info = seen("10.0.0.5", "HTTP_FORWARDED" => value)["ipwho"]
      expected = nil unless reads
      assert_equal [expected, expected ? nil : "no_public_ip"], [info["ip"], info["error"]], value
    end
  end

  def test_allow_countries_and_an_unknown_country
    assert_equal 200, get("/eu").status
    assert_equal 403, get("/au").status
    # A private address: the country is unknown.
    assert_equal 200, get("/au", peer: "10.0.0.1").status
    assert_equal 403, get("/strict", peer: "10.0.0.1").status
  end

  def test_a_rule_refuses_a_websocket_upgrade_before_the_action
    response = get("/ws", headers: { "HTTP_CONNECTION" => "Upgrade", "HTTP_UPGRADE" => "websocket" })
    assert_equal 403, response.status
  end

  def test_a_controller_rule_holds_for_every_spelling_of_the_path
    assert_equal "secret", get("/other").body
    ["/shop", "/shop/", "//shop", "/shop.json", "/shop.html", "/%73hop", "/SHOP", "/shop/x/.."].each do |path|
      refute_equal "secret", get(path).body, path
    end
    refute_equal "secret", get("/shop", headers: { "QUERY_STRING" => "a=1" }).body
  end

  def test_an_earlier_filter_answers_before_the_rule_unless_prepend
    assert_equal 302, get("/late-rule").status
    assert_equal 403, get("/first-rule").status
  end

  def test_a_rule_without_the_lookup_fails_loudly
    error = assert_raises(Ipwho::MissingLookup) do
      ShopController.action(:index).call(Rack::MockRequest.env_for("/shop"))
    end
    assert_match "config.ipwho.middleware", error.message
  end

  def test_a_controller_called_without_middleware_can_be_given_an_answer
    env = Rack::MockRequest.env_for("/shop", "ipwho.info" => Ipwho::Info.none("skipped"))
    status, = ShopController.action(:index).call(env)
    assert_equal 200, status
  end

  def test_mistakes_in_a_controller_fail_when_it_is_loaded
    [
      -> { block_countries "UK" },
      -> { block_countries "EU" },
      -> { block_countries "Germany" },
      -> { block_countries nil },
      -> { allow_countries },
      -> { allow_countries "" },
      -> { block_countries "DE", unknown: :deny },
      -> { block_countries "DE", status: 200 },
      -> { block_countries "DE", status: :found },
      -> { block_countries "DE", with: "x" },
      -> { block_countries "DE", onyl: :index }
    ].each do |mistake|
      assert_raises(ArgumentError) { Class.new(ActionController::Base).class_exec(&mistake) }
    end
    error = assert_raises(ArgumentError) { Class.new(ActionController::Base).class_exec { block_countries "uk" } }
    assert_match "GB", error.message
    # An empty value from the environment blocks nothing.
    Class.new(ActionController::Base).class_exec { block_countries(*"".split(",")) }
  end
end
