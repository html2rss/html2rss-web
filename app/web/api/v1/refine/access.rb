# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module Refine
          ##
          # Authentication and feature gating shared by refine endpoints.
          module Access
            class << self
              ##
              # Authenticates before checking flags so anonymous callers cannot discover
              # disabled refine capabilities.
              #
              # @param request [Rack::Request]
              # @return [Hash] authenticated account
              # @raise [Html2rss::Web::UnauthorizedError, Html2rss::Web::ForbiddenError]
              def ensure_allowed!(request)
                account = Auth.authenticate(request) or raise UnauthorizedError, 'Authentication required'
                raise ForbiddenError, 'Refine is disabled' unless Flags.refine_enabled?

                account
              end

              ##
              # {.ensure_allowed!} for endpoints that fetch the page, which also needs auto-source.
              #
              # @param request [Rack::Request]
              # @return [Hash] authenticated account
              # @raise [Html2rss::Web::UnauthorizedError, Html2rss::Web::ForbiddenError]
              def ensure_live_fetch_allowed!(request)
                ensure_allowed!(request).tap { raise AutoSourceDisabledError unless Flags.auto_source_enabled? }
              end
            end
          end
        end
      end
    end
  end
end
