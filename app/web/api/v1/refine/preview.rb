# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module Refine
          ##
          # Live extraction preview for the config a signed token would serve.
          #
          # Builds config through {Feeds::GeneratorInput}, the same expansion serving uses.
          # Selects {Html2rss::Curation::Test::Result} fields explicitly: +#to_h+ also carries the full RSS.
          module Preview
            # The person comparing selectors wants to see the list, not core's three samples.
            SAMPLE_LIMIT = 100
            # Item fields the preview publishes.
            ITEM_KEYS = %i[title url published_at].freeze

            class << self
              # @param request [Rack::Request]
              # @return [Hash{Symbol=>Object}] API success payload
              # @raise [Html2rss::Web::UnauthorizedError] without a valid access token
              # @raise [Html2rss::Web::ForbiddenError] when Refine or auto-source is disabled, or the URL is not allowed
              # @raise [Html2rss::Web::BadRequestError] on a malformed body, URL, strategy, selectors or options
              # @raise [Html2rss::Error] when the page could not be fetched, classified like suggest and create
              def call(request)
                account = Access.ensure_live_fetch_allowed!(request)
                body = JsonBody.object(request)
                config = config_for(body, PageUrl.required(body['url'], account))

                result = PageCache.within { Html2rss.test(config, min_items: 1, sample_limit: SAMPLE_LIMIT) }
                raise result.error if fetch_failure?(result)

                Response.success(response: request.response, data: fields(result))
              end

              private

              # Core reports a failed fetch on the result instead of raising. Answer it with the same
              # classified error as suggest and create; an empty extraction stays a preview outcome.
              #
              # @param result [Html2rss::Curation::Test::Result]
              # @return [Boolean]
              def fetch_failure?(result)
                error = result.error
                !error.nil? && error.kind != :empty
              end

              # The config a token minted from the same body would serve: selectors and top-level options
              # pass the same gates as feed creation.
              #
              # @param body [Hash{String=>Object}]
              # @param url [String]
              # @return [Hash{Symbol=>Object}]
              def config_for(body, url)
                selectors = SelectorsDocument.parse(body['selectors'])
                options = RefineOptionsDocument.parse(body.slice(*RefineOptionsDocument::KEYS), selectors:)
                Feeds::GeneratorInput.for_token(url:, strategy: body['strategy'], selectors:, options:)
              end

              # @param result [Html2rss::Curation::Test::Result]
              # @return [Hash{Symbol=>Object}]
              def fields(result)
                {
                  item_count: result.item_count,
                  sample_items: result.items.map { it.slice(*ITEM_KEYS) },
                  quality_report: result.quality_report&.to_h,
                  failure_kind: result.failure_kind&.to_sym,
                  validation_issues: result.validation_issues&.map(&:to_h),
                  failure: failure(result.error),
                  dom_outline: dom_outline(result)
                }
              end

              # Core puts the outline on the result of a run that rendered no items, and on the
              # NoItemsError of an automatic run that found none.
              #
              # @param result [Html2rss::Curation::Test::Result]
              # @return [Array<Hash>]
              def dom_outline(result)
                outline = result.dom_outline
                error = result.error
                outline.empty? && error.is_a?(::Html2rss::NoItemsError) ? error.dom_outline : outline
              end

              # Why a run that reached the page extracted nothing, in the classifier's words.
              #
              # @param error [Html2rss::Error, nil] only an empty extraction reaches a 200, see {.fetch_failure?}
              # @return [Hash{Symbol=>String}, nil] core kind, classified code and message
              def failure(error)
                return unless error

                decision = ErrorClassifier.classify(error)
                { kind: error.kind.to_s, code: decision.code, message: decision.message }
              end
            end
          end
        end
      end
    end
  end
end
