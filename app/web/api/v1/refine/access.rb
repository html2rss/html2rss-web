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
              # @param live_fetch [Boolean] whether the endpoint fetches the page
              # @return [Hash] authenticated account
              # @raise [Html2rss::Web::UnauthorizedError, Html2rss::Web::ForbiddenError]
              def ensure_allowed!(request, live_fetch: false)
                account = Auth.authenticate(request) or raise UnauthorizedError, 'Authentication required'
                raise ForbiddenError, 'Refine is disabled' unless Flags.refine_enabled?
                raise AutoSourceDisabledError if live_fetch && !Flags.auto_source_enabled?

                account
              end
            end
          end
        end
      end
    end
  end
end
