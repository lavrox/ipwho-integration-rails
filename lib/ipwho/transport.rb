# frozen_string_literal: true

module Ipwho
  # One GET with Net::HTTP, which does not follow redirects, so the key is never
  # sent anywhere else. Returns [status, body].
  module Transport
    def self.call(uri, headers, timeout)
      options = {
        use_ssl: uri.scheme == "https",
        open_timeout: timeout, read_timeout: timeout, write_timeout: timeout,
        max_retries: 0
      }
      Net::HTTP.start(uri.host, uri.port, **options) do |http|
        response = http.get(uri.request_uri, headers)
        [response.code.to_i, response.body]
      end
    end
  end
end
