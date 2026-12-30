# frozen_string_literal: true

# Settings made in config/initializers must count.
Rails.application.config.ipwho.skip = ->(request) { request.path == "/up" }
