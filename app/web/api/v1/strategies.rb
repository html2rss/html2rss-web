# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Strategy metadata endpoints for API v1.
        #
        # Exposes only lightweight strategy metadata so clients can render
        # choices without coupling to backend strategy internals.
        module Strategies
          PUBLIC_STRATEGIES = %i[default botasaurus].freeze

          class << self
            # @param _request [Rack::Request]
            # @return [Hash{Symbol=>Object}] response with strategy list.
            # @option return [Hash] :data strategies payload.
            # @option return [Array<Hash>] :strategies available strategy metadata.
            # @option return [Hash] :meta list metadata.
            # @option return [Integer] :total number of strategies.
            def index(_request)
              strategies = available.map do |name|
                {
                  id: name.to_s,
                  name: name.to_s,
                  display_name: display_name_for(name)
                }
              end

              Response.success(data: { strategies: strategies }, meta: { total: strategies.size })
            end

            # @return [Array<Symbol>] the public strategies this instance has registered
            def available = PUBLIC_STRATEGIES.select { |name| RequestService.strategy_registered?(name) }

            # @param name [String] a client-supplied strategy name
            # @return [Boolean] whether {.index} publishes it
            def published?(name) = available.any? { it.to_s == name }

            # @param raw [Object] a client-supplied strategy
            # @return [String, nil] the trimmed published name, or nil when blank
            # @raise [Html2rss::Web::BadRequestError] when {.index} does not publish it
            def published_name(raw)
              name = raw.to_s.strip
              return if name.empty?
              raise BadRequestError, 'Unsupported strategy' unless published?(name)

              name
            end

            private

            def display_name_for(name)
              case name.to_s
              when 'botasaurus' then 'Browser (Botasaurus)'
              else name.to_s.split('_').map(&:capitalize).join(' ')
              end
            end
          end
        end
      end
    end
  end
end
