# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module CreateFeed
          ##
          # Parses, normalizes and authorizes the client-supplied feed creation input.
          module Input
            # Top-level body keys collected into the signed Refine options, see {RefineOptionsDocument}.
            REFINE_OPTION_KEYS = %w[filters auto_source channel].freeze

            class << self
              # @param request [Rack::Request] HTTP request (query, form or JSON body).
              # @param account [Hash] authenticated account.
              # @return [FeedMetadata::CreateParams]
              # @raise [BadRequestError, ForbiddenError] on malformed or disallowed input.
              def call(request, account)
                JsonBody.enforce_limit!(request)
                params = request_params(request)
                selectors = validated_selectors(params['selectors'])
                FeedMetadata::CreateParams.new(url: PageUrl.required(params['url'], account),
                                               name: params['name'].to_s.strip.then { it unless it.empty? },
                                               selectors:, options: validated_options(params, selectors))
              end

              private

              def request_params(request)
                return request.params unless request.env['CONTENT_TYPE'].to_s.include?('application/json')

                request.GET.merge(JsonBody.object(request))
              end

              # Selectors are authored through Refine, so the refine kill switch (mint and render) applies to them.
              def validated_selectors(raw)
                selectors = SelectorsDocument.parse(raw)
                raise ForbiddenError, 'Refine is disabled' if selectors && !Flags.refine_enabled?

                selectors
              end

              # Refine options sit at the top level, config-shaped, under the same mint-and-render kill switch.
              def validated_options(params, selectors)
                options = RefineOptionsDocument.parse(params.slice(*REFINE_OPTION_KEYS), selectors:)
                raise ForbiddenError, 'Refine is disabled' if options && !Flags.refine_enabled?

                options
              end
            end
          end
        end
      end
    end
  end
end
