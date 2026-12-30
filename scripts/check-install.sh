#!/usr/bin/env bash
# Builds the gem, installs it into an empty gem folder the way `gem install`
# would, and runs the example app from it. No key and no call to the API: the
# request is from a private address, which is never sent.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

cd "$repo"
gem build ipwho-rails.gemspec --output "$scratch/ipwho-rails.gem"
cp example/config.ru "$scratch/config.ru"

cd "$scratch"
export GEM_HOME="$scratch/gems"
GEM_PATH="$GEM_HOME:$(ruby -e 'print Gem.default_dir')"
export GEM_PATH
gem install --no-document ./ipwho-rails.gem
IPWHO_API_KEY=not-a-key ruby -e '
  require "rack"
  require "rack/mock"
  app = Rack::Builder.parse_file("config.ru")
  spec = Gem.loaded_specs.fetch("ipwho-rails")
  abort "loaded from #{spec.full_gem_path}" unless spec.full_gem_path.start_with?(ENV.fetch("GEM_HOME"))
  response = Rack::MockRequest.new(app).get("/", "REMOTE_ADDR" => "127.0.0.1")
  abort "#{response.status} #{response.body}" unless response.status == 200 && response.body.include?("no_public_ip")
  puts "installed and loaded #{spec.full_name}"
'
