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
                feed_creation: { enabled: auto = Flags.auto_source_enabled?, access_token_required: auto,
                                 demo_token: }.compact,
                **customize_payload(router),
                catalog: { enabled: Flags.config_catalog_enabled?, url: "#{router.base_url}/api/v1/configs" }
              }
            end

            # The shipped placeholder token, while a development instance accepts it: the quickstart then needs no
            # token prompt. The value is public, and production refuses to boot with it.
            #
            # @return [String, nil]
            def demo_token
              token = RuntimeEnv::ADMIN_ACCESS_TOKEN_PLACEHOLDER
              token if RuntimeEnv.development? && AccountManager.get_account(token)
            end

            # Only an authenticated caller learns about Customize, as with {Customize::Access}; a guest without a
            # token is not authenticated, so it is not logged as an auth failure. With a {demo_token} every caller
            # holds a token.
            #
            # @param router [Roda::RodaRequest]
            # @return [Hash{Symbol=>Object}]
            def customize_payload(router)
              return {} unless demo_token || (Auth.extract_token(router) && Auth.authenticate(router))

              { customize: { enabled: Flags.customize_enabled? } }
            end
          end
        end
      end
    end
  end
end
