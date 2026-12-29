# frozen_string_literal: true

module Ipwho
  # Added to ActionDispatch::Request.
  module RequestMethods
    # What the middleware found (an Ipwho::Info), or nil when it did not run.
    def ipwho = get_header(Middleware::ENV_KEY)
  end
end
