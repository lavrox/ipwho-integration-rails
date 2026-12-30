# frozen_string_literal: true

module Ipwho
  # Added to ActionController::Base and ActionController::API.
  module Controller
    extend ActiveSupport::Concern

    FILTER_OPTIONS = %i[only except if unless prepend].freeze

    included do
      helper_method :ipwho if respond_to?(:helper_method)
    end

    class_methods do
      # Refuses visitors from the listed countries, as a before_action.
      #
      #   block_countries "AQ", only: :checkout, status: 451
      #
      # +unknown+ (:allow or :block) says what happens when the country is not
      # known, +status+ is the status of a refusal, and +with+ is a lambda that
      # sends your own response.
      def block_countries(*codes, unknown: :allow, status: 403, with: nil, **filters)
        ipwho_rule(Rule.new(codes, allow: false, unknown: unknown, status: status, with: with), filters)
      end

      # Lets through only visitors from the listed countries (and, unless
      # <tt>unknown: :block</tt>, visitors whose country is unknown).
      def allow_countries(*codes, unknown: :allow, status: 403, with: nil, **filters)
        ipwho_rule(Rule.new(codes, allow: true, unknown: unknown, status: status, with: with), filters)
      end

      private

      def ipwho_rule(rule, filters)
        extra = filters.keys - FILTER_OPTIONS
        raise ArgumentError, "ipwho: unknown option #{extra.first.inspect}" if extra.any?

        before_action(**filters) { |controller| controller.send(:apply_ipwho_rule, rule) }
      end
    end

    private

    # What is known about the visitor. Also available in views.
    def ipwho = request.ipwho

    def apply_ipwho_rule(rule)
      info = request.ipwho
      unless info
        raise MissingLookup, "ipwho: a country rule ran without the lookup, so the request is refused. " \
                             "Leave config.ipwho.middleware on, or add Ipwho::Middleware yourself."
      end
      return unless rule.refuses?(info.country_code)

      # Before anything renders: in an ActionController::Live action, rendering
      # sends the headers at once.
      keep_ipwho_refusal_private
      instance_exec(&rule.with) if rule.with
      # A before_action that renders stops the request. One that doesn't would let it through.
      render plain: Rule::MESSAGE, status: rule.status unless performed?
      # Again, in case with: set caching of its own.
      keep_ipwho_refusal_private
    end

    def keep_ipwho_refusal_private
      return if response.committed? # the headers are gone

      response.cache_control.clear # what expires_in and the like had set
      response.headers["Cache-Control"] = "private, no-store"
    end
  end
end
