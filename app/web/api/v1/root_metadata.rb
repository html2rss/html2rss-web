# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Builds the metadata payload for the API root endpoint; capabilities only authenticated callers may
        # discover are added for them.
        module RootMetadata
          class << self
            # @param router [Roda::RodaRequest]
            # @return [Hash{Symbol=>Object}]
            def build(router)
              {
                api: {
                  name: 'html2rss-web API',
                  description: 'RESTful API for converting websites to RSS feeds',
                  openapi_url: "#{router.base_url}/openapi.yaml"
                },
                instance: instance_payload(router)
              }
            end

            private

            # @param router [Roda::RodaRequest]
            # @return [Hash{Symbol=>Object}]
            def instance_payload(router)
              {
                feed_creation: { enabled: auto = Flags.auto_source_enabled?, access_token_required: auto },
                **refine_payload(router),
                catalog: { enabled: Flags.config_catalog_enabled?, url: "#{router.base_url}/api/v1/configs" }
              }
            end

            # Only an authenticated caller learns about Refine, as with {Refine::Access}; a guest without a
            # token is not authenticated, so it is not logged as an auth failure.
            #
            # @param router [Roda::RodaRequest]
            # @return [Hash{Symbol=>Object}]
            def refine_payload(router)
              return {} unless Auth.extract_token(router) && Auth.authenticate(router)

              { refine: { enabled: Flags.refine_enabled? } }
            end
          end
        end
      end
    end
  end
end
