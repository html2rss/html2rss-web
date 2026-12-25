# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module Customize
          ##
          # Ranked selector candidates derived from a live capture of the page.
          # Empty buckets are a successful response.
          module Suggestions
            # Upper bound for the client-supplied items selector hint.
            MAX_HINT_LENGTH = 256
            BUCKETS = %i[items title link published].freeze

            class << self
              # @param request [Rack::Request]
              # @return [Hash{Symbol=>Object}] API success payload
              # @raise [Html2rss::Web::UnauthorizedError] without a valid access token
              # @raise [Html2rss::Web::ForbiddenError] when Customize or auto-source is off, or the URL is not allowed
              # @raise [Html2rss::Web::BadRequestError] on a malformed body or URL, or an over-long items selector hint
              def call(request)
                account = Access.ensure_live_fetch_allowed!(request)
                body = JsonBody.object(request)
                url = PageUrl.required(body['url'], account)
                captured = PageCache.within do
                  Html2rss.capture(url, strategy: :auto, items_selector: hint(body['items_selector']),
                                        **Feeds::GeneratorInput.with_caller({}, 'create'))
                end

                Response.success(response: request.response, data: fields(captured))
              end

              private

              # @param captured [Html2rss::Curation::Capture::CaptureResult] the capture to publish
              # @return [Hash{Symbol=>Object}] public candidate buckets plus the strategy that fetched the page, and
              #   core's page outline when no items candidate was found
              def fields(captured)
                {
                  candidates: BUCKETS.to_h { [it, entries(captured.candidates[it])] },
                  strategy: captured.selected_strategy&.to_s,
                  segment_strategy: captured.segment_strategy&.to_s,
                  admission_drops: captured.admission_drops,
                  dom_outline: captured.dom_outline
                }
              end

              # @param raw [Object]
              # @return [String, nil]
              def hint(raw)
                text = raw.to_s.strip
                raise BadRequestError, 'items_selector is too long' if text.length > MAX_HINT_LENGTH

                text unless text.empty?
              end

              # @param candidates [Array<Hash>, nil]
              # @return [Array<Hash{Symbol=>Object}>] selector, sample and, for items, enhance
              def entries(candidates)
                Array(candidates).map { it.slice(:selector, :sample, :enhance) }
              end
            end
          end
        end
      end
    end
  end
end
