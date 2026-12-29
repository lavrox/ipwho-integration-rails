# frozen_string_literal: true

module Ipwho
  # Looks up each request's visitor. It never fails the request for a failed
  # lookup. The railtie adds it to a Rails app; read the result with
  # +request.ipwho+.
  class Middleware
    ENV_KEY = "ipwho.info"
    # Stands for a forwarded entry that is not an address. No proxy has it, so
    # Rails stops there, and it is never looked up.
    UNREADABLE = "0.0.0.0"
    PROBE = "192.0.2.77"
    private_constant :UNREADABLE, :PROBE

    # +client_ip+ and +skip+ are called with the ActionDispatch::Request. The
    # other options are those of Ipwho::Client.
    def initialize(app, client_ip: nil, skip: nil, **options)
      { client_ip: client_ip, skip: skip }.each do |name, hook|
        raise ConfigurationError, "ipwho: #{name} must respond to call" unless hook.nil? || hook.respond_to?(:call)
      end
      @app = app
      @client_ip = client_ip
      @skip = skip
      @client = Client.new(**options)
      @proxies = nil
      # Not an error yet: see Client#initialize.
      ::Rails.logger&.warn(Client::MISSING_KEY) if @client.key_missing?
    end

    def call(env)
      env[ENV_KEY] = look_up(ActionDispatch::Request.new(env))
      @app.call(env)
    end

    private

    def look_up(request)
      return Info.none("skipped") if @skip&.call(request)

      ip, header_ignored = @client_ip ? [@client_ip.call(request), false] : address(request)
      info = @client.lookup(ip)
      check_proxies(request, info, header_ignored)
      info
    end

    # Rails' request.remote_ip, when the connection comes from a trusted proxy.
    #
    # remote_ip takes X-Forwarded-For before the connection's own address, so
    # with no proxy in front, any visitor could choose it. A connection from a
    # public address that is not a trusted proxy is therefore the visitor, and
    # what it says in a header is not used.
    def address(request)
      peer = request.get_header("REMOTE_ADDR").to_s.split(/[,\s]+/).last
      return [peer, true] unless peer.nil? || trusted_proxy?(peer)

      [remote_ip(request), false]
    end

    # Rails' request.remote_ip, given the same headers, except in two cases
    # where it can return what the visitor wrote. Then it is asked about a copy
    # of the request with those headers put right.
    #
    # An entry it can't read, one with a port for example, is dropped by Rails,
    # which then takes the entry before it. And a visitor can add a second kind
    # of forwarding header next to the one your proxy writes; Rails then raises,
    # or in some releases believes the visitor. X-Forwarded-For is the one read.
    def remote_ip(request)
      forwarded_for, forwarded, client_ip =
        request.env.values_at("HTTP_X_FORWARDED_FOR", "HTTP_FORWARDED", "HTTP_CLIENT_IP")
      several = (forwarded_for && (forwarded || client_ip)) || (forwarded && client_ip)
      warn_several if several
      warn_forwarded_not_read if forwarded && !forwarded_for && !reads_forwarded?

      chain = forwarded_chain(forwarded_for, forwarded)
      readable = chain&.map { |entry| Address.bare(entry) || UNREADABLE }
      return request.remote_ip unless several || readable != chain

      kept = request.env.except("HTTP_X_FORWARDED_FOR", "HTTP_FORWARDED", "HTTP_CLIENT_IP")
      kept["HTTP_X_FORWARDED_FOR"] = readable.join(", ") if readable
      proxies = configured_proxies.presence || ActionDispatch::RemoteIp::TRUSTED_PROXIES
      ActionDispatch::RemoteIp::GetIp.new(ActionDispatch::Request.new(kept), false, proxies).to_s
    end

    # The addresses Rails would read: X-Forwarded-For, or without one, on the
    # releases that read it, the "for" values of Forwarded.
    def forwarded_chain(forwarded_for, forwarded)
      return forwarded_for.split(/[,\s]+/).reject(&:empty?) if forwarded_for
      return unless forwarded && reads_forwarded?

      Rack::Utils.forwarded_values(forwarded)&.[](:for)
    end

    # Rails 8.1 reads Forwarded and 8.0 does not. Rails is asked, rather than
    # its version checked, because Rack has a setting for this too.
    def reads_forwarded?
      return @reads_forwarded unless @reads_forwarded.nil?

      probe = ActionDispatch::Request.new("HTTP_FORWARDED" => "for=#{PROBE}")
      @reads_forwarded = ActionDispatch::RemoteIp::GetIp.new(probe, false, []).to_s == PROBE
    end

    def warn_several
      read = reads_forwarded? ? "X-Forwarded-For (or Forwarded, without one)" : "X-Forwarded-For"
      @client.warn_once("several_forwarding_headers",
                        "a request has more than one kind of forwarding header, so only #{read} " \
                        "was read. Have your proxy remove the ones it does not write.")
    end

    def warn_forwarded_not_read
      @client.warn_once("forwarded_header_not_read",
                        "a request has a Forwarded header and no X-Forwarded-For. Rails here does not " \
                        "read Forwarded, so the visitor's address was not taken from it. " \
                        "Have your proxy write X-Forwarded-For.")
    end

    def trusted_proxy?(peer)
      address = IPAddr.new(peer)
      address = address.native if address.ipv4_mapped?
      # Private and local ranges, which no visitor on the internet can connect
      # from, and whatever config.action_dispatch.trusted_proxies adds.
      @proxies ||= ActionDispatch::RemoteIp::TRUSTED_PROXIES + Array(configured_proxies)
      @proxies.any? { |proxy| proxy === address.to_s }
    rescue ArgumentError # not an address
      false
    end

    def configured_proxies
      ::Rails.application&.config&.action_dispatch&.trusted_proxies
    end

    # A wrong proxy setting usually means no visitor's country is ever right.
    def check_proxies(request, info, header_ignored)
      return unless request.get_header("HTTP_X_FORWARDED_FOR") || request.get_header("HTTP_FORWARDED")

      if info.error == "no_public_ip"
        @client.warn_once("no_public_ip",
                          "no public address for a forwarded request. " \
                          "Check config.action_dispatch.trusted_proxies or config.ipwho.client_ip.")
      elsif header_ignored
        @client.warn_once("untrusted_forwarded_header",
                          "ignored a forwarding header on a request that did not come from a trusted proxy. " \
                          "If your proxy or CDN connects from a public address, " \
                          "add it to config.action_dispatch.trusted_proxies.")
      end
    end
  end
end
