# frozen_string_literal: true

module Html2rss
  module Web
    module Routes
      ##
      # Mounts legacy static feed paths; any other GET is a 404.
      module FeedPages
        class << self
          # True for GET paths that the legacy static feed router serves.
          #
          # @param path [String]
          # @return [Boolean]
          def feed_path?(path) = feed_name_ok?(path.to_s.delete_prefix('/'))

          # @param router [Roda::RodaRequest]
          # @return [void]
          def call(router)
            router.get { serve_static_feed(router) }
          end

          private

          # @param name [String]
          # @return [Boolean]
          def feed_name_ok?(name)
            !name.empty? && (!name.include?('.') || name.end_with?('.json', '.xml', '.rss'))
          end

          # @param router [Roda::RodaRequest]
          # @return [String]
          # @raise [NotFoundError] when the path names no feed, so the 404 is negotiated like any other.
          def serve_static_feed(router)
            raise NotFoundError unless feed_path?(router.path_info)

            router.env[RequestTarget::ENV_KEY] = RequestTarget::FEED
            Feeds::Responder.call(
              request: router, target_kind: :static, identifier: requested_feed_name(router)
            )
          end

          # @param router [Roda::RodaRequest]
          # @return [String]
          def requested_feed_name(router) = router.path_info.delete_prefix('/')
        end
      end
    end
  end
end
