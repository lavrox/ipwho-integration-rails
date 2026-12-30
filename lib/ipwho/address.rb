# frozen_string_literal: true

module Ipwho
  # Reading and grouping IP addresses.
  module Address
    # Private, local and reserved ranges have no location, and asking about them
    # still uses a lookup, so these are not sent.
    NOT_PUBLIC = %w[
      0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
      192.168.0.0/16 192.0.0.0/24 192.0.2.0/24 198.18.0.0/15 198.51.100.0/24
      203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
      ::/128 ::1/128 64:ff9b::/96 2001:db8::/32 fc00::/7 fe80::/10 ff00::/8
    ].map { |range| IPAddr.new(range) }.freeze

    # The address in +value+ without a port, brackets or zone ID, or nil if it
    # is not one address.
    def self.bare(value)
      ip = value.to_s.strip
      # Some load balancers add a port: 203.0.113.7:5555 or [2001:db8::1]:5555.
      if ip.start_with?("[")
        bracketed = ip.match(/\A\[([^\]]*)\](:\d+)?\z/) or return nil
        ip = bracketed[1]
      elsif (with_port = ip.match(/\A([\d.]+):\d+\z/))
        ip = with_port[1]
      end
      ip = ip.split("%", 2).first.to_s # zone ID
      return nil unless ip.match?(/\A[\h:.]+\z/) # IPAddr would also take "1.2.3.0/24"

      IPAddr.new(ip)
      ip
    rescue ArgumentError # not an address
      nil
    end

    # The public address in +value+ as an IPAddr, or nil.
    def self.public_ip(value)
      ip = bare(value) or return nil
      address = IPAddr.new(ip)
      # An IPv4 address written as IPv6, in any spelling, is looked up as IPv4.
      address = address.native if address.ipv4_mapped?
      return nil if NOT_PUBLIC.any? { |range| range.include?(address) }

      address
    end

    # IPv4 addresses are cached one by one, and IPv6 addresses by their /64, the
    # block one connection usually gets, so a visitor who changes address inside
    # it doesn't use up a lookup each time.
    def self.cache_key(address)
      address.ipv4? ? address.to_s : "#{address.mask(64)}/64"
    end
  end
end
