# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Centralized error rendering for API and XML endpoints.
    #
    # Translates classified error decisions into formatted HTTP responses.
    module ErrorResponder
      JSON_MEDIA_TYPE = 'application/json'
      # Plain text stays the default; markdown and JSON need an explicit Accept preference.
      NOT_FOUND_MEDIA_TYPES = ['text/plain', Routes::AgentDiscovery::MARKDOWN_MEDIA_TYPE, JSON_MEDIA_TYPE].freeze

      class << self
        # Formats and renders an HTTP error response.
        #
        # @param request [Rack::Request]
        # @param response [Rack::Response]
        # @param error [StandardError]
        # @return [String] serialized response body
        def respond(request:, response:, error:)
          decision = ErrorClassifier.classify(error)
          response.status = decision.status
          apply_retry_after(response, decision.status)
          # Roda resets the response before the error handler, so feed errors re-state the navigation Vary.
          Feeds::Renderer.vary_on_navigation(response) if feed_request?(request)
          ErrorReporter.report(request:, error:, decision:) unless unrouted_page?(request, decision)

          return render_api_error(response, decision) if api_request?(request)
          return render_page_not_found(request, response, decision) if page_not_found?(request, decision)

          render_plain_error(response, decision)
        end

        private

        # A 404 outside +/api/v1+; token feeds under +/api/v1/feeds+ keep their plain feed errors.
        #
        # @param request [Rack::Request]
        # @param decision [ErrorClassifier::Decision]
        # @return [Boolean]
        def page_not_found?(request, decision) = decision.status == 404 && !RequestTarget.api_path?(request.path)

        # A page 404 for a path no route serves, such as scanner probes for +/.env+; it is no error to report.
        # A missing static feed is a feed request and stays reported.
        #
        # @param request [Rack::Request]
        # @param decision [ErrorClassifier::Decision]
        # @return [Boolean]
        def unrouted_page?(request, decision) = page_not_found?(request, decision) && !feed_request?(request)

        # @param request [Rack::Request]
        # @return [Boolean]
        def feed_request?(request) = request.env[RequestTarget::ENV_KEY] == RequestTarget::FEED

        # @param request [Rack::Request]
        # @param response [Rack::Response]
        # @param decision [ErrorClassifier::Decision]
        # @return [String]
        def render_page_not_found(request, response, decision)
          Feeds::Renderer.vary(response, 'Accept')
          Feeds::Renderer.expires_now(response)
          case Feeds::FormatNegotiation.preferred_media_type(request, NOT_FOUND_MEDIA_TYPES)
          in Routes::AgentDiscovery::MARKDOWN_MEDIA_TYPE then Routes::AgentDiscovery.render_not_found(request, response)
          in JSON_MEDIA_TYPE then render_api_error(response, decision)
          else feed_request?(request) ? render_plain_error(response, decision) : render_plain_not_found(response)
          end
        end

        # @param response [Rack::Response]
        # @return [String]
        def render_plain_not_found(response)
          response['Content-Type'] = Feeds::FormatNegotiation::TEXT_PLAIN_CONTENT_TYPE
          'Not found'
        end

        # @param response [Rack::Response]
        # @param status [Integer]
        # @return [void]
        def apply_retry_after(response, status)
          case status
          in 429 then response['Retry-After'] ||= Flags.rate_limit_window_seconds.to_s
          in 503 | 504 then response['Retry-After'] ||= Flags.retry_after_timeout_seconds.to_s
          else nil
          end
        end

        # @param request [Rack::Request]
        # @return [Boolean]
        def api_request?(request)
          case request.env[RequestTarget::ENV_KEY]
          in RequestTarget::FEED then false
          in RequestTarget::API then true
          else RequestTarget.api_path?(request.path)
          end
        end

        # @param response [Rack::Response]
        # @param decision [ErrorClassifier::Decision]
        # @return [String]
        def render_plain_error(response, decision) = Feeds::Renderer.render_error(decision.message, response:)

        # @param response [Rack::Response]
        # @param decision [ErrorClassifier::Decision]
        # @return [String]
        def render_api_error(response, decision)
          response['Content-Type'] = JSON_MEDIA_TYPE
          payload = decision.to_h.slice(:code, :message, :kind, :retryable, :next_action, :retry_action)
          payload[:issues] = decision.issues if decision.issues
          JSON.generate({ success: false, error: payload })
        end
      end
    end
  end
end
