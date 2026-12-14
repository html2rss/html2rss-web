# frozen_string_literal: true

module Html2rss
  module Web
    module Routes
      module ApiV1
        ##
        # Mounts feed-related API routes under `/api/v1/feeds`: create, render by token, and the
        # Customize actions on a feed draft.
        module FeedRoutes
          CUSTOMIZE_HANDLERS = {
            'validate' => Api::V1::Customize::Validate,
            'preview' => Api::V1::Customize::Preview,
            'suggestions' => Api::V1::Customize::Suggestions
          }.freeze

          class << self
            # @param router [Roda::RodaRequest]
            # @return [void]
            def call(router)
              router.on 'feeds' do
                # Before the token route: under not_allowed, `get String` answers other verbs on one segment with 405.
                CUSTOMIZE_HANDLERS.each { |path, action| router.post(path) { ApiV1.render_json(action.call(router)) } }
                render(router)
                router.is { router.post { ApiV1.render_json(Api::V1::CreateFeed.call(router)) } }

                raise NotFoundError
              end
            end

            private

            # Serves `GET /feeds/{token}`, a feed target although it lives under the API.
            #
            # @param router [Roda::RodaRequest]
            # @return [void]
            def render(router)
              router.get String do |token|
                router.env[RequestTarget::ENV_KEY] = RequestTarget::FEED
                Feeds::Responder.call(request: router, target_kind: :token, identifier: token)
              end
            end
          end
        end
      end
    end
  end
end
