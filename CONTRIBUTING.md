# Contributing to ipwho-rails

Notes for maintainers. To use the gem, see the [README](README.md).

## Development

```bash
bundle install
bundle exec rake test        # a real Rails app against a stand-in API
scripts/check-install.sh     # builds the gem, installs it into an empty gem folder and runs the example
```

To test with Rails 8.0: `rm Gemfile.lock && RAILS_VERSION=8.0 bundle install && RAILS_VERSION=8.0 bundle exec rake test`.

CI (`.github/workflows/ci.yml`) runs the tests with Rails 8.0 and 8.1, then the install check, on Ruby 3.3, 3.4 and 4.0. It has no API key and makes no calls to api.ipwho.org.

`test/reply-91.0.0.1.json` is a reply captured from the live API.

The middleware relies on two Rails internals that the tests cover: `ActionDispatch::RemoteIp::TRUSTED_PROXIES` and `ActionDispatch::RemoteIp::GetIp`. Run the tests against each new Rails release, patch releases included: Rails 8.1.4.1 changed how forwarding headers are checked.

## Publishing to RubyGems

From a fresh clone of `main`: `bundle install && bundle exec rake test && gem build ipwho-rails.gemspec && gem push ipwho-rails-0.1.0.gem`. The gemspec requires multi-factor sign-in to push. Before the first release, delete the "Until the first release" line from the README.

RubyGems has no keywords field. Set `lavrox`, `ipwho`, `geoip` and `ip-geolocation` as the repository's topics when it is made public.

## Layout

`lib/ipwho/` (`client.rb` lookups and cache, `middleware.rb`, `controller.rb` country rules, `railtie.rb`) · `test/` · `example/config.ru` · `scripts/check-install.sh`.
