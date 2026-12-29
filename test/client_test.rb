# frozen_string_literal: true

require "test_helper"
require "pp"
require "socket"

class ClientTest < Minitest::Test
  def answering(status, body) = FakeApi.new { [status, body.b] }

  def test_an_address_with_no_known_country_is_not_in_the_eu
    # The shape returned for 2606:4700:4700::1111 on 29 December 2026.
    api = answering(200, '{"success":true,"data":{"currency":null,"geoLocation":{"countryCode":null,"country":null,"is_in_eu":true}}}')
    info = client(api).lookup("2606:4700:4700::1111")
    assert_nil info.country_code
    assert_nil info.eu?
    assert_nil info.currency
    assert_nil info.timezone
    assert_nil info.vpn?
    assert_nil info.error
  end

  def test_sends_the_key_in_a_header_only
    api = FakeApi.new
    client(api, timeout: 2).lookup("91.0.0.1")
    call = api.calls.first
    assert_equal "https://api.ipwho.org/ip/91.0.0.1?get=geoLocation,timezone,currency,security", call[:url]
    assert_equal({ "X-API-Key" => "test-key", "User-Agent" => "ipwho-rails/#{Ipwho::VERSION}" }, call[:headers])
    assert_equal 2.0, call[:timeout]
  end

  def test_the_answer_cannot_be_changed_by_a_request
    info = client.lookup("91.0.0.1")
    assert info.data.frozen?
    assert info.data["geoLocation"]["city"].frozen?
    assert info.country_code.frozen?
  end

  def test_the_real_transport_does_not_follow_a_redirect
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    requests = []
    thread = Thread.new do
      loop do
        socket = server.accept
        request = +""
        while (line = socket.gets) && line != "\r\n"
          request << line
        end
        requests << request
        socket.write "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:#{port}/elsewhere\r\n" \
                     "Content-Length: 0\r\nConnection: close\r\n\r\n"
        socket.close
      end
    rescue IOError, SystemCallError
      nil
    end
    status, = Ipwho::Transport.call(URI("http://127.0.0.1:#{port}/ip/91.0.0.1"), { "X-API-Key" => "test-key" }, 2)
    assert_equal 302, status
    assert_equal 1, requests.size
    assert_match(/^x-api-key: test-key\r$/i, requests.first)
  ensure
    server&.close
    thread&.join(1)
  end

  def test_one_lookup_for_repeat_and_simultaneous_requests
    api = FakeApi.new do
      sleep 0.05
      [200, GERMANY.b]
    end
    subject = client(api)
    answers = Array.new(5) { Thread.new { subject.lookup("91.0.0.1").country_code } }.map(&:value)
    assert_equal ["DE"] * 5, answers
    subject.lookup("91.0.0.1")
    assert_equal 1, api.calls.size
  end

  def test_looks_an_address_up_again_when_the_cache_time_is_over
    api = FakeApi.new
    subject = client(api, cache_ttl: 0.001)
    subject.lookup("91.0.0.1")
    sleep 0.01
    subject.lookup("91.0.0.1")
    assert_equal 2, api.calls.size
  end

  def test_keeps_at_most_max_entries_addresses
    api = FakeApi.new
    subject = client(api, max_entries: 1)
    %w[91.0.0.1 91.0.0.2 91.0.0.1].each { |ip| subject.lookup(ip) }
    assert_equal 3, api.calls.size
  end

  def test_private_and_reserved_addresses_are_not_sent
    api = FakeApi.new
    subject = client(api)
    [nil, "", "0.1.2.3", "10.0.0.1", "100.64.0.1", "127.0.0.1", "169.254.1.1", "172.16.0.1", "192.168.1.5",
     "192.0.0.1", "192.0.2.1", "198.18.0.1", "198.51.100.7", "203.0.113.9", "224.0.0.1", "240.0.0.1",
     "::", "::1", "fd00::1", "fe80::1%eth0", "ff02::1", "64:ff9b::5b00:1", "2001:db8::1",
     "::ffff:127.0.0.1", "::ffff:a00:1", "garbage", "91.0.0.0/8", "91.0.0.1:port", "[91.0.0.1", "091.0.0.1",
     "\xff".b].each do |ip|
      info = subject.lookup(ip)
      assert_equal "no_public_ip", info.error, ip.inspect
      assert_nil info.ip
    end
    assert_empty api.calls
  end

  def test_cleans_ports_brackets_zones_and_ipv4_mapped_forms
    api = FakeApi.new
    subject = client(api)
    cases = {
      "91.0.0.1:5555" => "91.0.0.1", "::ffff:91.0.0.2" => "91.0.0.2", "::ffff:5b00:3" => "91.0.0.3",
      "::FFFF:5B00:0004" => "91.0.0.4", "0:0:0:0:0:ffff:5b00:5" => "91.0.0.5",
      "0000:0000:0000:0000:0000:ffff:91.0.0.6" => "91.0.0.6", "[::ffff:91.0.0.7]:443" => "91.0.0.7",
      "[2a02:8100::1]:443" => "2a02:8100::1", "[2a02:8100:1::1]" => "2a02:8100:1::1",
      "2a02:8100:2::1%eth0" => "2a02:8100:2::1"
    }
    cases.each { |sent, ip| assert_equal ip, subject.lookup(sent).ip, sent }
    assert_equal cases.size, api.calls.size # one each: they are different visitors
  end

  def test_ipv6_addresses_in_one_block_share_a_lookup
    api = FakeApi.new
    subject = client(api)
    assert_equal "2a02:8100:1:2::1", subject.lookup("2a02:8100:1:2::1").ip
    second = subject.lookup("2a02:8100:0001:0002:ffff:ffff:ffff:ffff")
    assert_equal ["2a02:8100:1:2:ffff:ffff:ffff:ffff", "DE"], [second.ip, second.country_code]
    assert_equal 1, api.calls.size
    subject.lookup("2a02:8100:1:3::1")
    subject.lookup("2a02:8100::1")
    assert_equal 3, api.calls.size
  end

  def test_failures_say_why
    cases = [
      ["not_found", answering(404, '{"success":false,"message":"Reserved range/Invalid IP address"}')],
      ["http_404", answering(404, "<html>not found</html>")],
      ["http_404", answering(404, "{}")],
      ["invalid_api_key", answering(401, '{"error":"invalid_api_key"}')],
      ["missing_entitlement", answering(403, '{"error":"missing_entitlement"}')],
      ["rate_limit_exceeded", answering(429, '{"error":"rate_limit_exceeded"}')],
      ["runtime_unavailable", answering(503, '{"error":"runtime_unavailable"}')],
      ["http_500", answering(500, '{"success":false,"message":"lookup error"}')],
      ["http_302", answering(302, "")],
      ["bad_response", answering(200, "<html>")],
      ["bad_response", answering(200, "[1]")],
      ["bad_response", answering(200, '{"success":true,"data":null}')],
      ["bad_response", answering(200, '{"success":true,"data":"no"}')],
      ["network_error", FakeApi.new { raise SocketError, "no such host" }],
      ["network_error", FakeApi.new { nil }],
      ["timeout", FakeApi.new { raise Net::ReadTimeout }]
    ]
    cases.each do |code, api|
      reported = []
      info = client(api, on_error: ->(error) { reported << error.code }).lookup("91.0.0.1")
      assert_equal code, info.error
      assert_nil info.country_code, code
      assert_nil info.data, code
      assert_equal(code == "not_found" ? [] : [code], reported)
    end
  end

  def test_the_time_limit_holds_whatever_the_transport_does
    api = FakeApi.new do
      sleep 2
      [200, GERMANY.b]
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_equal "timeout", client(api, timeout: 0.05).lookup("91.0.0.1").error
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
  end

  def test_at_most_a_hundred_lookups_run_at_once
    release = Thread::Queue.new
    api = FakeApi.new do
      release.pop
      [200, GERMANY.b]
    end
    subject = client(api, timeout: 0.5)
    errors = Array.new(150) { |i| Thread.new { subject.lookup("91.0.1.#{i + 1}").error } }.map(&:value)
    assert_equal ["timeout"], errors.uniq
    assert_operator api.calls.size, :<=, 100
  ensure
    release&.close
  end

  def test_after_a_refusal_it_stops_calling_for_a_while
    [401, 403, 429].each do |status|
      api = answering(status, '{"error":"rate_limit_exceeded"}')
      subject = client(api)
      subject.lookup("91.0.0.1")
      info = subject.lookup("91.0.0.2")
      assert_equal ["rate_limit_exceeded", "91.0.0.2"], [info.error, info.ip], status.to_s
      assert_equal 1, api.calls.size, status.to_s
    end
  end

  def test_after_a_burst_limit_it_calls_again_about_a_second_later
    api = FakeApi.new { |_, n| n == 1 ? [429, '{"error":"burst_limit_exceeded"}'] : [200, GERMANY.b] }
    subject = client(api)
    subject.lookup("91.0.0.1")
    sleep 1.1
    assert_equal "DE", subject.lookup("91.0.0.1").country_code
  end

  def test_a_late_burst_refusal_does_not_cut_a_longer_pause
    api = FakeApi.new do |uri, _|
      burst = uri.path.end_with?("91.0.0.2")
      sleep(burst ? 0.06 : 0.005)
      [429, %({"error":"#{burst ? "burst_limit_exceeded" : "rate_limit_exceeded"}"})]
    end
    subject = client(api)
    %w[91.0.0.1 91.0.0.2].map { |ip| Thread.new { subject.lookup(ip) } }.each(&:join)
    sleep 1.1
    assert_equal "rate_limit_exceeded", subject.lookup("91.0.0.3").error
    assert_equal 2, api.calls.size
  end

  def test_a_known_country_is_kept_when_a_later_lookup_fails
    [500, 429].each do |status|
      api = FakeApi.new { |_, n| n == 1 ? [200, GERMANY.b] : [status, '{"error":"rate_limit_exceeded"}'] }
      subject = client(api, cache_ttl: 0.001)
      3.times do
        assert_equal "DE", subject.lookup("91.0.0.1").country_code, status.to_s
        sleep 0.01
      end
    end
  end

  def test_nothing_reported_or_printed_contains_the_key
    key = "secret-key-123"
    reported = []
    api = FakeApi.new { raise "bad header: #{key}" }
    subject = client(api, api_key: key, on_error: ->(error) { reported << [error, $!] })
    subject.lookup("91.0.0.1")
    error, current = reported.fetch(0)
    assert_nil current
    assert_nil error.cause
    printed = [error.message, error.inspect, error.full_message, subject.inspect, subject.pretty_inspect, subject.to_s].join
    refute_includes printed, key
  end

  def test_a_failing_on_error_does_not_break_the_lookup
    subject = client(answering(500, "{}"), on_error: ->(_) { raise "logger down" })
    assert_equal "http_500", subject.lookup("91.0.0.1").error
    subject.warn_once("x", "y")
  end

  def test_an_interrupted_lookup_does_not_leave_others_waiting
    api = FakeApi.new do
      sleep 0.3
      [200, GERMANY.b]
    end
    subject = client(api)
    first = Thread.new { subject.lookup("91.0.0.1") }
    sleep 0.05
    second = Thread.new { subject.lookup("91.0.0.1") }
    sleep 0.05
    first.kill
    assert second.join(2), "the second request never returned"
    assert_equal "network_error", second.value.error
  end

  def seconds
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  def test_an_abandoned_lookup_is_waited_for_briefly_then_replaced
    subject = client(timeout: 0.2)
    # What a thread stopped just after announcing its lookup leaves behind.
    subject.define_singleton_method(:refresh) { |*| raise "stopped" }
    assert_raises(RuntimeError) { subject.lookup("91.0.0.1") }
    subject.singleton_class.send(:remove_method, :refresh)

    info = nil
    assert_operator seconds { info = subject.lookup("91.0.0.1") }, :<, 1
    assert_equal ["timeout", "91.0.0.1"], [info.error, info.ip]
    sleep 0.4
    assert_equal "DE", subject.lookup("91.0.0.1").country_code
  end

  def test_when_no_thread_can_be_started_the_request_goes_on_and_no_slot_is_lost
    subject = client(timeout: 0.2)
    errors = nil
    threads = Thread.singleton_class
    threads.alias_method(:real_new, :new) # Thread has a "new" of its own
    begin
      threads.define_method(:new) { |*, &_| raise ThreadError, "can't create Thread" }
      errors = (1..150).map { |i| subject.lookup("91.0.3.#{i}").error }
    ensure
      threads.alias_method(:new, :real_new)
      threads.remove_method(:real_new)
    end
    assert_equal ["network_error"], errors.uniq
    assert_equal "DE", subject.lookup("91.0.0.1").country_code
  end

  def test_a_forked_process_starts_with_free_slots_and_nothing_pending
    parent = Process.pid
    release = Thread::Queue.new
    api = FakeApi.new do
      release.pop if Process.pid == parent
      [200, GERMANY.b]
    end
    subject = client(api, timeout: 3)
    threads = Array.new(100) { |i| Thread.new { subject.lookup("91.0.2.#{i + 1}") } }
    200.times do
      break if api.calls.size == 100

      sleep 0.01
    end
    assert_equal 100, api.calls.size

    reader, writer = IO.pipe
    child = fork do
      reader.close
      same = subject.lookup("91.0.2.1") # was being looked up
      other = subject.lookup("91.0.4.1") # needs a slot
      writer.write("#{same.country_code} #{other.country_code}")
      writer.close
      exit!(0)
    end
    writer.close
    assert_equal "DE DE", reader.read
    Process.wait(child)
  ensure
    release&.close
    threads&.each(&:join)
    reader&.close
  end
end
