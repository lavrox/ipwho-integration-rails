# ipwho-rails

IP geolocation for [Rails](https://rubyonrails.org), using the [IPWho.org](https://www.ipwho.org) IP geolocation API. Add the gem and each request carries the visitor's country, currency, time zone and VPN and Tor flags. Block or allow countries with one more line.

No dependencies beyond Rails (`actionpack` and `railties`). Tested with Ruby 3.3, 3.4 and 4.0, and Rails 8.0 and 8.1.

## Install

```bash
bundle add ipwho-rails
```

Until the first release, install from GitHub: add `gem "ipwho-rails", github: "lavrox/ipwho-integration-rails"` to your `Gemfile` and run `bundle install`.

## Set up

Get an API key from the [free plan](https://www.ipwho.org/free-plan) (2,000 lookups a day, no card), and keep it on your server:

```bash
export IPWHO_API_KEY=your-key
```

Or set it from Rails credentials:

```ruby
# config/initializers/ipwho.rb
Rails.application.configure do
  config.ipwho.api_key = Rails.application.credentials.ipwho_api_key
end
```

## Use

The gem adds its middleware to your app. There is nothing else to mount.

```ruby
class ShopController < ApplicationController
  block_countries "AQ"

  def index
    render plain: "Prices in #{ipwho.currency || "USD"}"
  end
end

class MembersController < ApplicationController
  allow_countries "AU", "NZ"
end
```

`ipwho` is available in controllers and views, and `request.ipwho` wherever you have the request.

## What `request.ipwho` holds

For the address `91.0.0.1`:

| Method | Example | |
| --- | --- | --- |
| `ip` | `"91.0.0.1"` | The public address that was looked up. |
| `country_code` | `"DE"` | Two-letter country code. |
| `country` | `"Germany"` | |
| `eu?` | `true` | Is the country in the EU. |
| `currency` | `"EUR"` | The currency of the country. |
| `timezone` | `"Europe/Berlin"` | IANA time zone name. |
| `vpn?` | `false` | VPN flag. |
| `tor?` | `false` | Tor flag. |
| `data` | `{"geoLocation" => …, "timezone" => …, "currency" => …, "security" => …}` | The API's reply, with its own key names (for example `postal_Code`). Frozen. |
| `error` | `nil` | Why there is no answer, if there is none. |

Any value can be `nil`. The API often has no region or city. Location from an IP address is an estimate, and a visitor using a VPN can appear to be in another country. The VPN and Tor flags are basic signals, not a fraud check.

## Block or allow countries

```ruby
block_countries "AQ"                               # 403 for these
block_countries "AQ", status: 451                  # your own status
block_countries "AQ", only: %i[new create]         # or except:, if:, unless:
allow_countries "AU", unknown: :block              # only these
block_countries "AQ", with: -> { redirect_to "/not-available" } # your own response
```

For the whole app, put the line in `ApplicationController`. A `with:` that sends nothing gets the default refusal. A refusal is marked `Cache-Control: private, no-store`. If a CDN or page cache answers without running your app, your rules don't run, so don't let it cache the pages you guard.

**What a rule does not cover.** A rule is a `before_action`, so it covers the actions of the controller it is in and of controllers that inherit from it, and nothing answered before them:

- A filter declared earlier that redirects or renders (a sign-in check, for example) answers first. Declare the rule above it, or add `prepend: true`.
- Requests answered by middleware never reach a controller: for example a Warden (Devise) failure app, OmniAuth's request phase, a mounted engine or Rack app, Action Cable, and files in `public/`.
- Controllers that don't inherit from the one with the rule, including other gems' controllers.

A refused `ActionController::Live` action or WebSocket upgrade handled by a controller is refused before the action starts; a stream that is already open is not checked again. In a `Live` controller, have `with:` use `render`: Rails' `redirect_to` there can send the headers before the redirect status is set.

## When there is no answer

**By default, a visitor whose country is unknown is let through**, by both `block_countries` and `allow_countries`. This includes the case where your daily lookups have run out. Pass `unknown: :block` to refuse unknown visitors instead. That also refuses visitors on your own machine or private network, and every new visitor while lookups can't be made.

A country that is already known stays known: if a later lookup for that address fails or is refused, the last answer is used.

A failed lookup never fails the request (an error raised by your own `client_ip` or `skip` is handled like any other error in your app). `request.ipwho.error` says what happened:

| `error` | Meaning |
| --- | --- |
| `no_public_ip` | The address is private, local or missing. Nothing was sent. |
| `not_found` | The API does not recognise the address. |
| `skipped` | Your `skip` returned true. |
| `timeout`, `network_error`, `bad_response`, `http_500`, `runtime_unavailable` and similar | The lookup failed. It is tried again after a minute. |
| `invalid_api_key`, `missing_entitlement`, `rate_limit_exceeded`, `burst_limit_exceeded` and other [API refusals](https://www.ipwho.org/docs/gettingstarted/errors) (401, 403, 429) | The API refused. The middleware stops calling for a minute (a second for the burst limit), then tries again. |

Failures are written to `Rails.logger.warn`. Set `config.ipwho.on_error` to send them elsewhere. Your key is never in them.

The app boots without a key, so that assets can be precompiled without secrets. It logs a warning, and the first request from a public address raises `Ipwho::ConfigurationError`.

## Behind a proxy

The middleware uses Rails' [`request.remote_ip`](https://api.rubyonrails.org/classes/ActionDispatch/RemoteIp.html), with three differences. First: Rails reads `X-Forwarded-For` before the connection's own address, so with no proxy in front, a visitor could choose their address. The middleware only takes `remote_ip` when the connection comes from a private or local address or from a proxy in `config.action_dispatch.trusted_proxies`. Otherwise it uses the connection's own address.

A proxy on your private network needs no setting, as long as it writes `X-Forwarded-For` (below). For a proxy or CDN that connects from public addresses, add its ranges, keeping Rails' own list:

```ruby
# config/environments/production.rb
config.action_dispatch.trusted_proxies =
  ActionDispatch::RemoteIp::TRUSTED_PROXIES + ["203.0.113.0/24"].map { |range| IPAddr.new(range) } # your CDN's ranges
```

Until you do, you get no country, or the proxy's country, with no error for the latter. Trust too much, and a visitor can choose their own address and get past your rules.

**Your proxy must write `X-Forwarded-For`** (adding to what is there), not only `X-Real-IP`: Rails does not read `X-Real-IP`, and would take an `X-Forwarded-For` that the visitor sent.

Second: Rails drops an `X-Forwarded-For` entry it can't read, such as an address with a port (`203.0.113.7:5555`), and takes the entry before it, which a visitor may have written. The gem removes the port and reads the address. If an entry is something else, the address is unknown. This changes `request.ipwho` only, not your app's own `request.remote_ip`.

Third: a visitor can send `Forwarded` or `Client-Ip` next to the header your proxy writes. The gem then reads `X-Forwarded-For`. Rails itself can raise `ActionDispatch::RemoteIp::IpSpoofAttackError` where your app reads `request.remote_ip` for a request whose headers disagree.

**`Forwarded`:** Rails 8.0 does not read it, so a proxy that writes only `Forwarded` gives you no country, or the proxy's country; have it write `X-Forwarded-For`. Rails 8.1 reads it when there is no `X-Forwarded-For`, so a proxy that writes only `Forwarded` must remove any `X-Forwarded-For` a visitor sends.

On a host that puts the address in its own header, set `client_ip`:

```ruby
config.ipwho.client_ip = ->(request) { request.headers["CF-Connecting-IP"] } # only if Cloudflare is in front
```

The guide to [a visitor's real IP address](https://www.ipwho.org/guides/get-visitor-ip-address) covers common hosts.

## Lookups and caching

Each new visitor address uses one lookup (IPv6 addresses in the same /64 share one). The answer is kept in memory for 24 hours, and requests that arrive together share one lookup. A restart empties the cache, and each process keeps its own. At most 100 lookups run at once in a process. Bots have IP addresses too, so count their traffic when you choose a plan.

## Options

Set them on `config.ipwho`, in `config/` or `config/initializers/`.

| Option | Default | |
| --- | --- | --- |
| `api_key` | `ENV["IPWHO_API_KEY"]` | Sent in the `X-API-Key` header, never in the URL. |
| `timeout` | `1.5` | Seconds a request waits for a lookup. |
| `cache_ttl` | 24 hours | Seconds an answer is kept. |
| `max_entries` | `10_000` | Most addresses kept in memory. |
| `client_ip` | the rules above | Called with the request; returns the visitor's address. |
| `skip` | none | Called with the request; true makes no lookup. Country rules then treat the country as unknown. Compare `request.path`. |
| `on_error` | `Rails.logger.warn` | Gets an `Ipwho::LookupError` with `code` and `status`. |
| `transport` | `Net::HTTP` | Called with `(uri, headers, timeout)`; returns `[status, body]`. For tests or an outbound proxy. |
| `middleware` | `true` | Set to `false` to add `Ipwho::Middleware` yourself. |

## Your tests

Requests in your tests come from a private or local address, which is never sent, so they need no key and make no calls. Their country is unknown, so a rule with `unknown: :block` refuses them. Controller tests (`ActionController::TestCase`, or RSpec controller specs) don't run middleware, and a rule there raises `Ipwho::MissingLookup`. Give the request an answer first:

```ruby
@request.env["ipwho.info"] = Ipwho::Info.none("skipped")
```

## Privacy

The gem sends visitors' IP addresses to IPWho.org. IP addresses can be personal data, so say so in your privacy notice.

## Links

- [IPWho.org](https://www.ipwho.org)
- [Free API key](https://www.ipwho.org/free-plan)
- [API documentation](https://www.ipwho.org/docs)
- [Source](https://github.com/lavrox/ipwho-integration-rails)

Built and run by [Lavrox](https://lavrox.com). MIT licence.
