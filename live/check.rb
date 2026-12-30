# frozen_string_literal: true

# One real lookup with the gem's client and its own Net::HTTP transport.
require "logger"
require "rails"
require "ipwho-rails"

def fail_with(reason)
  puts "LIVE FAIL #{reason}"
  exit 1
end

fail_with("IPWHO_API_KEY is empty") if ENV["IPWHO_API_KEY"].to_s.strip.empty?

begin
  # More time than a web request gets. The key is read from IPWHO_API_KEY.
  info = Ipwho::Client.new(timeout: 10, on_error: ->(_) {}).lookup("91.0.0.1")
rescue StandardError => e
  fail_with(e.class.name)
end

unless info.error.nil? && info.country_code.to_s.match?(/\A[A-Z]{2}\z/) && info.currency && info.timezone
  fail_with("error=#{info.error || "incomplete_answer"}")
end

puts "LIVE OK country=#{info.country_code} currency=#{info.currency} timezone=#{info.timezone}"
