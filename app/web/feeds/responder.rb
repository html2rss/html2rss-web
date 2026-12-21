# frozen_string_literal: true

module Html2rss
  module Web
    module Feeds
      # Resolves, renders, and emits feed responses for both token and legacy routes.
      module Responder
        FEED_PAGE_PATH = '/#/feed/'
        private_constant :FEED_PAGE_PATH

        class << self
          # Browser navigations get a 303 to the public feed page; every other request gets the feed bytes.
          # A request with a query string is served as a feed, because the page's hash route drops the query.
          #
          # @param request [Rack::Request]
          # @param target_kind [Symbol]
          # @param identifier [String]
          # @return [String] serialized feed body, or an empty body for the redirect.
          def call(request:, target_kind:, identifier:)
            Renderer.vary_on_navigation(request.response)
            return redirect_to_feed_page(request) if browser_navigation?(request)

            render_feed(request, target_kind, identifier)
          rescue StandardError => error
            emit_failure(target_kind:, identifier:, error:)
            raise
          end

          private

          # @param request [Rack::Request]
          # @param target_kind [Symbol]
          # @param identifier [String]
          # @return [String]
          def render_feed(request, target_kind, identifier)
            feed_request = Contracts::Request.from_rack_request(request, target_kind:, identifier:)
            resolved_source = SourceResolver.call(feed_request)
            result = Service.call(resolved_source)
            Renderer.render(result, response: request.response, request:).tap { emit_result(resolved_source, result) }
          end

          # @param request [Rack::Request]
          # @return [Boolean]
          def browser_navigation?(request)
            request.get_header('HTTP_SEC_FETCH_DEST') == 'document' &&
              request.get_header('HTTP_SEC_FETCH_MODE') == 'navigate' && request.query_string.to_s.empty?
          end

          # @param request [Rack::Request]
          # @return [String] empty body
          def redirect_to_feed_page(request)
            path = FormatNegotiation.strip_known_extension(request.path).delete_prefix('/')
            request.response.status = 303
            request.response['Location'] = "#{FEED_PAGE_PATH}#{path}"
            ''
          end

          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [void]
          def emit_result(resolved_source, result)
            Observability.emit(
              event_name: 'feed.render',
              outcome: result.status == :ok ? 'success' : 'failure',
              details: render_details(resolved_source, cache: result.cache_status.to_s, **status_details(result)),
              level: result.status == :ok ? :info : Observability.failure_level(result.decision.status)
            )
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [Hash{Symbol=>Object}]
          def status_details(result)
            case result.status
            in :ok then feed_status_details(result)
            in :empty then empty_status_details(result)
            in :error then failure_details_for(result)
            end
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [Hash{Symbol=>Object}]
          def empty_status_details(result)
            {
              reason: empty_reason_for(result),
              **failure_details_for(result)
            }
          end

          # Projects Decision + Diagnostics fields already on the result (no new inventory).
          #
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [Hash{Symbol=>Object}]
          def failure_details_for(result)
            failure_details(
              error_code: result.decision.code,
              error_class: result.error_class,
              error_message: result.error_message || result.client_message,
              cacheable: result.decision.cacheable,
              diagnostics: result.diagnostics
            )
          end

          # Shared failure detail shape for RenderResult and exception emit paths.
          #
          # @param error_code [String]
          # @param error_class [String, nil]
          # @param error_message [String, nil]
          # @param cacheable [Boolean]
          # @param diagnostics [Html2rss::Web::ErrorClassifier::Diagnostics]
          # @return [Hash{Symbol=>Object}]
          def failure_details(error_code:, error_class:, error_message:, cacheable:, diagnostics:)
            { error_code:, error_class:, error_message:, cacheable:, **diagnostics.to_h }.compact
          end

          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param extras [Hash{Symbol=>Object}]
          # @return [Hash{Symbol=>Object}]
          def render_details(resolved_source, **extras)
            { url: resolved_source.url, **extras, strategy: resolved_source.strategy,
              feed_name: resolved_source.feed_name }.compact
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [Hash{Symbol=>Object}]
          def feed_status_details(result)
            status = result.scraper_status
            status ? { scraper_status: status.to_h } : {}
          end

          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [String]
          def empty_reason_for(result)
            reason = result.empty_reason
            raise ArgumentError, 'empty RenderResult requires empty_reason' if reason.to_s.empty?

            reason
          end

          # @param target_kind [Symbol]
          # @param identifier [String]
          # @param error [StandardError]
          # @return [void]
          def emit_failure(target_kind:, identifier:, error:)
            decision = ErrorClassifier.classify(error)
            details = failure_details(
              error_code: decision.code, error_class: error.class.name, error_message: error.message,
              cacheable: decision.cacheable, diagnostics: ErrorClassifier::Diagnostics.from_error(error)
            )
            details[:feed_name] = identifier if target_kind == :static
            emit_failure_event(details, decision)
          end

          # @param details [Hash{Symbol=>Object}]
          # @param decision [Html2rss::Web::ErrorClassifier::Decision]
          # @return [void]
          def emit_failure_event(details, decision)
            level = Observability.failure_level(decision.status)
            Observability.emit(event_name: 'feed.render', outcome: 'failure', level:, details:)
          end
        end
      end
    end
  end
end
