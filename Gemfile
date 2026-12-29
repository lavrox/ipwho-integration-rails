# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# CI runs the tests with each of these: RAILS_VERSION=8.0 or 8.1.
rails_version = ENV.fetch("RAILS_VERSION", "8.1")
gem "actionpack", "~> #{rails_version}.0"
gem "actionview", "~> #{rails_version}.0"
gem "railties", "~> #{rails_version}.0"

gem "minitest", ">= 5.25"
gem "rake"
# Only to run example/config.ru.
gem "rackup"
gem "webrick"
