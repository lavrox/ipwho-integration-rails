# frozen_string_literal: true

require_relative "lib/ipwho/version"

Gem::Specification.new do |spec|
  spec.name = "ipwho-rails"
  spec.version = Ipwho::VERSION
  spec.authors = ["Lavrox"]
  spec.summary = "IP geolocation for Rails with the IPWho.org API (https://www.ipwho.org)."
  spec.description = "Rails middleware for the IPWho.org IP geolocation API (https://www.ipwho.org): " \
                     "the visitor's country, currency, time zone and VPN/Tor flags on each request, " \
                     "with country block and allow lists."
  spec.homepage = "https://www.ipwho.org"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata = {
    "source_code_uri" => "https://github.com/lavrox/ipwho-integration-rails",
    "bug_tracker_uri" => "https://github.com/lavrox/ipwho-integration-rails/issues",
    "allowed_push_host" => "https://rubygems.org",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir["lib/**/*.rb", "README.md", "LICENSE"]
  spec.require_paths = ["lib"]

  spec.add_dependency "actionpack", ">= 8.0", "< 9"
  spec.add_dependency "railties", ">= 8.0", "< 9"
end
