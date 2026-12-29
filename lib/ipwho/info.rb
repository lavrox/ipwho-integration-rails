# frozen_string_literal: true

module Ipwho
  # What is known about a request's visitor. nil means "not known".
  #
  # +eu+ is nil when there is no country code. +data+ is the API's "data" object
  # with its own key names, without timezone.current_time. +error+ says why
  # there is no answer, and is nil when there is one.
  Info = Data.define(:ip, :country_code, :country, :eu, :currency, :timezone, :vpn, :tor, :data, :error) do
    def self.none(error, ip: nil)
      new(**members.to_h { |name| [name, nil] }, ip: ip, error: error)
    end

    def eu? = eu

    def vpn? = vpn

    def tor? = tor

    # So that <tt>render json: request.ipwho</tt> works.
    def as_json(options = nil) = to_h.as_json(options)
  end
end
