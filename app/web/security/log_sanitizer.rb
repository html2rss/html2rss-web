# frozen_string_literal: true

require 'digest'
require 'html2rss/url'

module Html2rss
  module Web
    ##
    # Sanitizes request paths and log payloads before they are emitted.
    module LogSanitizer
      FEED_TOKEN_ROUTE = %r{\A(/api/v1/feeds/)([^/?]+?)(\.(?:json|xml|rss))?\z}
      PATH_KEYS = Set['endpoint', 'path'].freeze
      URL_PATTERN = %r{https?://[^\s"'<>]+}i

      class << self
        # @param path [String, nil]
        # @return [String, nil]
        def sanitize_path(path)
          return if path.nil?
          return path.to_s if Routes::ApiV1::FeedRoutes.customize_path?(path.to_s)

          path.to_s.sub(FEED_TOKEN_ROUTE, '\1[REDACTED]\3')
        end

        # Redacts embedded URLs and optionally truncates free-form log text.
        #
        # @param text [Object]
        # @param limit [Integer, nil]
        # @return [String]
        def sanitize_text(text, limit: nil)
          sanitized = text.to_s.gsub(URL_PATTERN) { redacted_url(it) }
          return sanitized if limit.nil?

          sanitized[0, limit]
        end

        # @param details [Hash]
        # @return [Hash]
        def sanitize_details(details)
          details.each_with_object({}) do |(key, value), sanitized|
            sanitized[key] = sanitize_value(key, value)
          end
        end

        private

        # @param key [Object]
        # @param value [Object]
        # @return [Object]
        def sanitize_value(key, value)
          case value
          in Hash then sanitize_details(value)
          in Array then value.map { sanitize_value(key, it) }
          in String if key.to_s == 'error_message' then sanitize_text(value, limit: 200)
          else
            return sanitize_url(value) if url_key?(key)
            return sanitize_path(value) if path_key?(key)

            value
          end
        end

        # @param url [String]
        # @return [String]
        def redacted_url(url)
          host, scheme, hash = sanitize_url(url).values_at(:host, :scheme, :hash)
          host ? "#{scheme}://#{host}/[#{hash}]" : "[#{hash}]"
        end

        # @param key [Object]
        # @return [Boolean]
        def url_key?(key) = key.to_s.then { it == 'url' || it.end_with?('_url', '_urls') }

        # @param key [Object]
        # @return [Boolean]
        def path_key?(key) = PATH_KEYS.include?(key.to_s)

        # @param value [Object]
        # @return [Hash{Symbol=>Object}, Object]
        def sanitize_url(value)
          url = value.to_s
          return value if url.empty?

          channel = Url.for_channel(url)
          { host: channel.host, scheme: channel.scheme, hash: url_digest(url) }
        rescue StandardError
          { hash: url_digest(url) }
        end

        # @param url [String]
        # @return [String] short stable digest that correlates log lines without exposing the URL.
        def url_digest(url) = Digest::SHA256.hexdigest(url)[0, 12]
      end
    end
  end
end
