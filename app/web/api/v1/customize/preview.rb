# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module Customize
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
            # Longest excerpt a created feed's item carries, the length the result page shows.
            EXCERPT_LIMIT = 240

            class << self
              # @param request [Rack::Request]
              # @return [Hash{Symbol=>Object}] API success payload
              # @raise [Html2rss::Web::UnauthorizedError] without a valid access token
              # @raise [Html2rss::Web::ForbiddenError] when Customize or auto-source is off, or the URL is not allowed
              # @raise [Html2rss::Web::BadRequestError] on a malformed body, URL, strategy, selectors or options
              # @raise [Html2rss::Error] when the page could not be fetched, classified like suggest and create
              def call(request)
                account = Access.ensure_live_fetch_allowed!(request)
                body = JsonBody.object(request)
                config = config_for(body, PageUrl.required(body['url'], account))

                result = PageCache.within do
                  Html2rss.test(config, min_items: 1, sample_limit: SAMPLE_LIMIT, request_id: RequestContext.request_id)
                end
                raise result.error if fetch_failure?(result)

                Response.success(response: request.response, data: fields(result))
              end

              # The one core run create makes: it yields the feed to serve and the first preview together, and
              # leaves the page in {PageCache} for a first change that keeps the request (filters, selectors); a
              # language or fetch-method change alters the request and fetches again. Callers have the access checks
              # behind them. A zero +min_items+ keeps an empty extraction a feed result, as feed
              # serving treats it; the native-feed probe is left to the first live preview, since it costs requests.
              #
              # @param config [Hash{Symbol=>Object}] the generator input serving would run
              # @return [Html2rss::Curation::Test::Result]
              def extract(config)
                PageCache.within do
                  Html2rss.test(config, min_items: 0, probe_native_feed: false, sample_limit: 0,
                                        request_id: RequestContext.request_id)
                end
              end

              # What the result page shows for a feed create just made, in the shape {.call} answers, so it needs
              # no further request. The list is the feed's own JSON Feed items, the ones the page would read.
              # With the +run+ behind the feed, +looks_poor+ says whether core rates the feed poor
              # ({Html2rss::Curation::Test::QualityReport#rating}); it is absent when core does not rate the feed
              # (a config with selectors) or the scrape came from the feed cache. With +detailed+ (Customize on)
              # the Customize fields (quality, suggestions) come along.
              #
              # @param feed_result [Html2rss::FeedResult] the created feed's scrape
              # @param run [Html2rss::Curation::Test::Result, nil] {.extract}'s result, nil when the scrape came
              #   from the feed cache
              # @param detailed [Boolean] whether to send the Customize fields
              # @return [Hash{Symbol=>Object}]
              def created(feed_result, run, detailed:)
                items = feed_result.to_json_feed.fetch(:items)
                shown = { item_count: items.size, sample_items: items.first(SAMPLE_LIMIT).map { created_item(it) } }
                return shown unless run

                rating = run.quality_report&.rating
                shown = shown.merge(looks_poor: rating == 'poor') if rating
                detailed ? fields(run).merge(shown) : shown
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
                options = CustomizeOptionsDocument.parse(body.slice(*CustomizeOptionsDocument::KEYS), selectors:)
                strategy = Strategies.published_name(body['strategy'])
                Feeds::GeneratorInput.with_caller(
                  Feeds::GeneratorInput.for_token(url:, strategy:, selectors:, options:), 'create'
                )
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
                  dom_outline: result.dom_outline
                }
              end

              # @param item [Hash{Symbol=>Object}] a JSON Feed item
              # @return [Hash{Symbol=>Object}]
              def created_item(item)
                { title: item[:title], url: item[:url], published_at: item[:date_published],
                  excerpt: item[:content_text]&.slice(0, EXCERPT_LIMIT) }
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
