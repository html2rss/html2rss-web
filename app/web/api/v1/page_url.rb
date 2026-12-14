# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Client-supplied page URL admission shared by create and customize requests: normalizes a bare
        # hostname or protocol-relative URL, canonicalizes it, and checks the account allow-list.
        module PageUrl
          HOSTNAME_INPUT_REGEXP = %r{
            \A(localhost(?::\d+)?|(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?|(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?)
            (?:[/?#].*)?\z
          }ix

          class << self
            ##
            # @param raw_url [Object]
            # @param account [Hash]
            # @return [String] canonical page URL the account may reach
            # @raise [Html2rss::Web::BadRequestError, Html2rss::Web::ForbiddenError]
            def required(raw_url, account)
              optional(raw_url, account) or raise BadRequestError, 'URL parameter is required'
            end

            ##
            # @param raw_url [Object]
            # @param account [Hash]
            # @return [String, nil] canonical page URL, nil when none was sent
            # @raise [Html2rss::Web::BadRequestError, Html2rss::Web::ForbiddenError] when present but unusable
            def optional(raw_url, account)
              url = normalized(raw_url)
              return if url.empty?

              url = UrlValidator.canonical_url(url) or raise BadRequestError, 'Invalid URL format'
              raise ForbiddenError, 'URL not allowed for this account' unless UrlValidator.url_allowed?(account, url)

              url
            end

            private

            # @param raw_url [Object]
            # @return [String]
            def normalized(raw_url)
              url = raw_url.to_s.strip
              return "https:#{url}" if url.start_with?('//')

              HOSTNAME_INPUT_REGEXP.match?(url) ? "https://#{url}" : url
            end
          end
        end
      end
    end
  end
end
