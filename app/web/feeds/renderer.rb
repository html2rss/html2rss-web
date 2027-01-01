# frozen_string_literal: true

require 'json'
require 'time'

module Html2rss
  module Web
    module Feeds
      ##
      # Builds feed HTTP envelopes: status, headers, and serialized bodies.
      module Renderer # rubocop:disable Metrics/ModuleLength
        PLAIN_RESPONSE_STATUSES = Set[:empty, :error].freeze
        # A stale copy is already past its freshness: caches may keep it but must revalidate before reuse.
        STALE_HEADERS = {
          'X-Html2rss-Stale' => 'true', 'Expires' => '0', 'Cache-Control' => 'max-age=0,must-revalidate'
        }.freeze

        class << self
          # Renders a RenderResult and configures the HTTP response headers and status.
          # Every body goes through {ConditionalGet}, which tags a 200 and may answer it with a 304.
          #
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param response [Rack::Response]
          # @param request [Rack::Request]
          # @return [String] serialized feed representation, or an empty body for a 304
          def render(result, response:, request:)
            format = FormatNegotiation.format_for_request(request)
            response.status = result.http_status
            response['Content-Type'] = response_content_type(result, format)
            apply_cache_headers(response, result)
            apply_vary_and_links(response, result, request)
            apply_diagnostic_headers(response, result)
            ConditionalGet.call(render_body(result, format, request), response:, request:)
          end

          # Renders an error body and configures the HTTP response headers and status.
          # Empty and error responses are always plain text.
          #
          # @param message [String] the error message to display.
          # @param response [Rack::Response] the Rack response.
          # @return [String] plain-text error body
          def render_error(message, response:)
            response['Content-Type'] = FormatNegotiation::TEXT_PLAIN_CONTENT_TYPE
            expires_now(response)

            call_error(message: message)
          end

          # Feed bytes depend on whether the request is a browser navigation, so every feed response says so.
          #
          # @param response [Rack::Response]
          # @return [void]
          def vary_on_navigation(response) = vary(response, 'Sec-Fetch-Dest', 'Sec-Fetch-Mode')

          # Adds fields to the Vary header, keeping those already set.
          #
          # @param response [Rack::Response]
          # @param fields [Array<String>]
          # @return [void]
          def vary(response, *fields)
            existing = response['Vary'].to_s.split(',').map(&:strip).reject(&:empty?)
            response['Vary'] = (existing + fields).to_set.join(', ')
          end

          # Forbids any cache from storing the response.
          #
          # @param response [Rack::Response]
          # @return [void]
          def expires_now(response)
            response['Expires'] = '0'
            response['Cache-Control'] = 'private,max-age=0,no-cache,no-store,must-revalidate'
          end

          private

          # @param response [Rack::Response]
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [void]
          def apply_diagnostic_headers(response, result)
            status_obj = result.scraper_status
            apply_strategy_header(response, status_obj)

            diagnostics = diagnostics_for(result, status_obj)
            set_header_if_present(response, 'X-Html2rss-Render-Ms', diagnostics.render_ms)
            set_header_if_present(response, 'X-Html2rss-Request-Id', own_scraper_id(result, diagnostics.request_id))
          end

          # Only a +:miss+ is a fetch this request ran; a hit, coalesced or stale result carries another request's
          # scraper ID, which stays out of this response.
          #
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param id [String, nil] the scraper request ID from the scrape's diagnostics
          # @return [String, nil] the ID when this request's own fetch sent it
          def own_scraper_id(result, id) = (id if result.cache_status == :miss)

          def apply_strategy_header(response, status_obj)
            set_header_if_present(response, 'X-Html2rss-Strategy', status_obj&.selected_strategy)
          end

          # Prefers gem feed status attempts on success; otherwise RenderResult diagnostics.
          #
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param status_obj [Object, nil]
          # @return [Html2rss::Web::ErrorClassifier::Diagnostics]
          def diagnostics_for(result, status_obj)
            return result.diagnostics unless status_obj

            ErrorClassifier::Diagnostics.from_attempts(status_obj.strategy_attempts)
          end

          def set_header_if_present(response, header_name, value) = (response[header_name] = value.to_s if value)

          # @param response [Rack::Response]
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param request [Rack::Request]
          # @return [void]
          def apply_vary_and_links(response, result, request)
            if result.status == :ok
              apply_alternate_links(response, request)
              vary(response, 'Accept', 'Host')
            else
              vary(response, 'Accept')
            end
          end

          # Serializes a RenderResult into the requested format.
          #
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param format [Symbol] :rss or :json_feed
          # @param request [Rack::Request]
          # @return [String] serialized feed or plain-text empty/error body
          def render_body(result, format, request)
            case result.status
            when :ok
              render_success(result, format, request:)
            when :empty
              plain_text_body(result.client_message)
            else
              call_error(message: result.client_message)
            end
          end

          # Renders a plain-text error body.
          #
          # @param message [String] the error message to display.
          # @return [String] plain-text error body
          def call_error(message:)
            plain_text_body("Failed to generate feed: #{message}")
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param format [Symbol]
          # @return [String]
          def response_content_type(result, format)
            return FormatNegotiation::TEXT_PLAIN_CONTENT_TYPE if plain_response?(result)

            FormatNegotiation.content_type(format)
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [Boolean]
          def plain_response?(result)
            PLAIN_RESPONSE_STATUSES.include?(result.status)
          end

          # @param response [Rack::Response]
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [void]
          def apply_cache_headers(response, result)
            return expires_now(response) unless result.cacheable?
            return STALE_HEADERS.each { |name, value| response[name] = value } if result.cache_status == :stale

            expires(response, result.ttl_seconds, cache_control: 'public')
          end

          # @param response [Rack::Response]
          # @param seconds [Integer]
          # @param cache_control [String, nil]
          # @return [void]
          def expires(response, seconds, cache_control: nil)
            return expires_now(response) if seconds <= 0

            response['Expires'] = (Time.now + seconds).httpdate
            cache_value = "max-age=#{seconds}"
            cache_value += ",#{cache_control}" if cache_control
            response['Cache-Control'] = cache_value
          end

          # @param response [Rack::Response]
          # @param request [Rack::Request]
          # @return [void]
          def apply_alternate_links(response, request)
            # Path-absolute relative targets (RFC 8288) so reverse-proxy Host/DNS cannot leak.
            base_path = FormatNegotiation.strip_known_extension(FormatNegotiation.request_path(request))
            rss_url = "#{base_path}.xml"
            json_url = "#{base_path}.json"

            response['Link'] = [
              "<#{rss_url}>; rel=\"alternate\"; type=\"application/rss+xml\"",
              "<#{json_url}>; rel=\"alternate\"; type=\"application/feed+json\""
            ].join(', ')
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @param format [Symbol]
          # @param request [Rack::Request]
          # @return [String]
          def render_success(result, format, request:)
            feed_result = result.payload.feed
            return feed_result.to_rss.to_s unless format == FormatNegotiation::JSON_FEED

            feed_url = "#{request.base_url}#{FormatNegotiation.request_path(request)}"
            JSON.generate(feed_result.to_json_feed(feed_url:))
          end

          # @param message [String]
          # @return [String]
          def plain_text_body(message)
            message.to_s.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F]/, '').strip
          end
        end
      end
    end
  end
end
