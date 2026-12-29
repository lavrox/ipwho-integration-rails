# frozen_string_literal: true

module Ipwho
  # A country rule ran for a request that was never looked up.
  class MissingLookup < StandardError; end

  # A checked block list or allow list.
  class Rule
    MESSAGE = "Sorry, this is not available in your country."

    attr_reader :status, :with

    def initialize(codes, allow:, unknown: :allow, status: 403, with: nil)
      name = allow ? "allow_countries" : "block_countries"
      @allow = allow
      @codes = check_codes(name, codes)
      if allow && @codes.empty?
        raise ArgumentError, "#{name}: the list is empty, which would block every country"
      end
      raise ArgumentError, "#{name}: unknown must be :allow or :block" unless %i[allow block].include?(unknown)

      @unknown = unknown
      @status = status.is_a?(Symbol) ? Rack::Utils.status_code(status) : status
      unless @status.is_a?(Integer) && @status.between?(400, 599)
        raise ArgumentError, "#{name}: status must be from 400 to 599 (use with: to redirect)"
      end
      raise ArgumentError, "#{name}: with must be a Proc or lambda" unless with.nil? || with.is_a?(Proc)

      @with = with
    end

    # Is a visitor from +country_code+ refused? nil means the country is unknown.
    def refuses?(country_code)
      return @unknown == :block if country_code.nil?

      @codes.include?(country_code.upcase) != @allow
    end

    private

    def check_codes(name, values)
      values.flatten.each_with_object([]) do |value, codes|
        unless value.is_a?(String) || value.is_a?(Symbol)
          raise ArgumentError, "#{name}: #{value.inspect} is not a two-letter country code"
        end

        code = value.to_s.strip
        next if code.empty?
        raise ArgumentError, "#{name}: #{value.inspect} is not a two-letter country code" unless code.match?(/\A[a-z]{2}\z/i)

        code = code.upcase
        raise ArgumentError, "#{name}: use \"GB\" for the United Kingdom" if code == "UK"
        raise ArgumentError, "#{name}: \"EU\" is not a country. List each one, or check ipwho.eu?" if code == "EU"

        codes << code
      end
    end
  end
end
