# frozen_string_literal: true

module Ipwho
  # A setting that can't work.
  class ConfigurationError < StandardError; end

  # What on_error receives. It never holds the API key or the error from the
  # HTTP client. It is not raised.
  class LookupError < StandardError
    attr_reader :code, :status

    def initialize(code, status = nil, message = nil)
      @code = code
      @status = status
      super(message ? "ipwho: #{message}" : "ipwho: lookup failed (#{code}#{", HTTP #{status}" if status})")
    end
  end

  # Looks up addresses and keeps the answers. Safe to use from many threads.
  class Client
    API_URL = "https://api.ipwho.org/ip/"
    FIELDS = "geoLocation,timezone,currency,security"
    # The most lookups running at once, so that a name server or network that
    # hangs can't pile up threads without limit.
    MAX_IN_FLIGHT = 100
    # How long after its time limit a lookup that has not ended is given up on.
    GRACE = 0.1
    MISSING_KEY = "ipwho: set IPWHO_API_KEY or config.ipwho.api_key. Free key: https://www.ipwho.org/free-plan"

    Entry = Struct.new(:result, :known, :expires, :pending)
    Outcome = Struct.new(:info, :ttl, :answered, :failure)

    # One running lookup, which other requests for the address wait on.
    class Pending
      # When it should have ended, on the monotonic clock.
      attr_reader :due

      def initialize(due)
        @due = due
        @done = Thread::Queue.new
        @result = nil
      end

      # The result, or nil if there is none after +seconds+.
      def wait(seconds)
        @done.pop(timeout: [seconds, 0].max) # returns at once when closed
        @result
      end

      def resolve(result)
        @result = result
        @done.close
      end
    end
    private_constant :Entry, :Outcome, :Pending

    # +timeout+ and +cache_ttl+ are in seconds. A missing key is reported at the
    # first lookup that would be sent, not here, so that an app can boot without
    # it (for example to precompile assets) and its tests, whose addresses are
    # private, still run.
    def initialize(api_key: nil, timeout: 1.5, cache_ttl: 86_400, max_entries: 10_000, on_error: nil, transport: nil)
      api_key = ENV["IPWHO_API_KEY"] if api_key.nil?
      raise ConfigurationError, "ipwho: api_key must be a String" unless api_key.nil? || api_key.is_a?(String)

      key = api_key.to_s.strip
      raise ConfigurationError, "ipwho: the API key has a control character in it" if key.match?(/[[:cntrl:]]/)

      check_number(:timeout, timeout, positive: true)
      check_number(:cache_ttl, cache_ttl, positive: false)
      unless max_entries.is_a?(Integer) && max_entries >= 1
        raise ConfigurationError, "ipwho: max_entries must be a whole number of at least 1"
      end

      { on_error: on_error, transport: transport }.each do |name, value|
        raise ConfigurationError, "ipwho: #{name} must respond to call" unless value.nil? || value.respond_to?(:call)
      end

      @key_missing = key.empty?
      # A closure, so that printing the client can't show the key.
      @headers = -> { { "X-API-Key" => key, "User-Agent" => "ipwho-rails/#{VERSION}" } }
      @timeout = timeout.to_f
      @cache_ttl = cache_ttl.to_f
      @max_entries = max_entries
      @on_error = on_error || method(:log)
      @transport = transport || Transport
      @slots = Thread::SizedQueue.new(MAX_IN_FLIGHT)
      @pid = Process.pid
      @mutex = Mutex.new
      @cache = {} # oldest first
      @paused_until = 0.0
      @pause_code = nil
      @warned = {}
    end

    def inspect = "#<Ipwho::Client>"

    def key_missing? = @key_missing

    # What is known about one address, from the cache or from the API. It never
    # raises for a failed lookup: +error+ says what happened.
    def lookup(ip)
      address = Address.public_ip(ip)
      return Info.none("no_public_ip") unless address
      raise ConfigurationError, MISSING_KEY if @key_missing

      text = address.to_s
      # Addresses in one IPv6 block share an answer, so put this one on it.
      find(Address.cache_key(address), text).with(ip: text)
    end

    # Reports a setup problem to on_error, the first time only.
    def warn_once(code, message)
      first = @mutex.synchronize { @warned[code] ? false : (@warned[code] = true) }
      report(LookupError.new(code, nil, message)) if first
    end

    private

    def check_number(name, value, positive:)
      ok = value.is_a?(Numeric) && value.to_f.finite? && (positive ? value.to_f.positive? : value.to_f >= 0)
      raise ConfigurationError, "ipwho: #{name} must be a number of seconds#{" above 0" if positive}" unless ok
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # A fork copies the cache but none of the threads that were looking up, so
    # their slots and unfinished lookups are dropped. Puma's fork_worker forks a
    # worker that has already served requests.
    def start_afresh
      @mutex.synchronize do
        next if @pid == Process.pid

        @slots = Thread::SizedQueue.new(MAX_IN_FLIGHT)
        @cache.each_value { |entry| entry.pending = nil }
        @pid = Process.pid
      end
    end

    def find(key, ip)
      start_afresh unless @pid == Process.pid
      entry = waiting = mine = nil
      @mutex.synchronize do
        entry = @cache[key]
        # One that is overdue was abandoned (a thread stopped before it could
        # say so), so it is replaced, not waited for.
        if entry&.pending && entry.pending.due > now
          waiting = entry.pending # requests that arrive together share one lookup
        elsif entry && entry.expires > now
          return entry.result
        elsif @paused_until > now
          # The last real answer is used when a new lookup can't be made, so a
          # failure doesn't turn a known country into an unknown one.
          return entry&.known || Info.none(@pause_code)
        else
          entry ||= Entry.new(nil, nil, 0.0, nil)
          entry.pending = mine = Pending.new(now + @timeout + GRACE)
          @cache.delete(key)
          @cache[key] = entry
          @cache.delete(@cache.each_key.first) if @cache.size > @max_entries
        end
      end
      return refresh(entry, mine, ip) unless waiting

      waiting.wait(waiting.due - now) || entry.known || Info.none("timeout")
    end

    def refresh(entry, pending, ip)
      outcome = result = nil
      begin
        outcome = fetch(ip)
      ensure
        # Also when this thread is interrupted, or others would wait for ever.
        @mutex.synchronize do
          entry.known = outcome.info if outcome&.answered
          result = entry.known || outcome&.info || Info.none("network_error")
          # A lookup that was given up on must not undo the one that replaced it.
          if entry.pending.equal?(pending)
            entry.result = result
            entry.expires = now + (outcome ? outcome.ttl : 0)
            entry.pending = nil
          end
        end
        pending.resolve(result)
      end
      report(outcome.failure) if outcome.failure
      result
    end

    # A broken error hook must not break the request.
    def report(failure)
      @on_error.call(failure)
    rescue StandardError
      nil
    end

    def log(error)
      logger = ::Rails.logger
      logger ? logger.warn(error.message) : Kernel.warn(error.message)
    end

    def failed(code, ttl, status = nil)
      Outcome.new(Info.none(code), ttl, false, LookupError.new(code, status))
    end

    def fetch(ip)
      status, body = request(ip)
      return failed(status, 60) if status.is_a?(String)

      reply = parse(body)
      if status == 200 && reply["success"] == true && reply["data"].is_a?(Hash)
        return Outcome.new(info_from(reply["data"]), @cache_ttl, true, nil)
      end
      # Only the API's own "no such address" reply counts. Any other 404 (a proxy
      # or routing fault) is a failure that is tried again.
      return Outcome.new(Info.none("not_found"), @cache_ttl, true, nil) if status == 404 && reply["success"] == false

      code = string(reply["error"]) || (status == 200 ? "bad_response" : "http_#{status}")
      return failed(code, 60, status) unless [401, 403, 429].include?(status)

      pause(code)
      failed(code, 0, status)
    end

    def pause(code)
      wait = code == "burst_limit_exceeded" ? 1 : 60
      @mutex.synchronize do
        ends = now + wait
        # A short pause arriving late must not cut a longer one.
        if ends > @paused_until
          @paused_until = ends
          @pause_code = code
        end
      end
    end

    # [status, body], or ["timeout"] or ["network_error"]. The limit holds for
    # the whole call, name lookup included, whatever the transport does.
    def request(ip)
      ends = now + @timeout
      slots = @slots
      return ["timeout"] unless slots.push(true, timeout: @timeout)

      worker = nil
      begin
        worker = Thread.new do
          Thread.current.report_on_exception = false
          begin
            status, body = @transport.call(URI("#{API_URL}#{ip}?get=#{FIELDS}"), @headers.call, @timeout)
            [Integer(status), body]
          rescue Timeout::Error, Errno::ETIMEDOUT
            ["timeout"]
          rescue StandardError
            # The error is not passed on: it could carry request details.
            ["network_error"]
          ensure
            slots.pop
          end
        end
      rescue ThreadError # no more threads can be started
        return ["network_error"]
      ensure
        slots.pop unless worker
      end
      # A thread that is too slow is left to end on its own timeouts. Its slot
      # stays taken until it does.
      worker.join([ends - now, 0].max) ? worker.value : ["timeout"]
    end

    def parse(body)
      reply = JSON.parse(body.to_s.dup.force_encoding(Encoding::UTF_8))
      reply.is_a?(Hash) ? reply : {}
    rescue JSON::ParserError, EncodingError
      {}
    end

    def info_from(data)
      geo = object(data["geoLocation"])
      zone = object(data["timezone"])
      currency = object(data["currency"])
      security = object(data["security"])
      # current_time is the time of the lookup; kept in a cache it would be wrong.
      zone.delete("current_time")
      code = string(geo["countryCode"])
      Info.new(
        ip: nil,
        country_code: code,
        country: string(geo["country"]),
        # With no country the API can still say is_in_eu: true, so it is not trusted.
        eu: code ? boolean(geo["is_in_eu"]) : nil,
        currency: string(currency["code"]),
        timezone: string(zone["time_zone"]),
        vpn: boolean(security["isVpn"]),
        tor: boolean(security["isTor"]),
        data: deep_freeze(data),
        error: nil
      )
    end

    def object(value) = value.is_a?(Hash) ? value : {}

    def string(value) = value.is_a?(String) && !value.empty? ? value.freeze : nil

    def boolean(value) = value == true || value == false ? value : nil

    # The answer is shared by every request that gets it.
    def deep_freeze(value)
      case value
      when Hash then value.each_value { |item| deep_freeze(item) }
      when Array then value.each { |item| deep_freeze(item) }
      end
      value.freeze
    end
  end
end
