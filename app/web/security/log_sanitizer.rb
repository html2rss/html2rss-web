# frozen_string_literal: true

require 'digest'
require 'html2rss/url'

module Html2rss
  module Web
    ##
    # Sanitizes request paths and log payloads before they are emitted.
    module LogSanitizer
      FEED_TOKEN_ROUTE = %r{\A/+api/+v1/+feeds/+([^/?]+?)(\.(?:json|xml|rss))?\z}i
      FEED_TOKEN_PREFIX = %r{\A/+api/+v1/+feeds/+[^/?].*\z}mi
      PATH_KEYS = Set['endpoint', 'path'].freeze
      BOUNDED_KEYS = Set['feed_name', 'strategy', 'user_agent', 'reason', 'request_id'].freeze
      MESSAGE_LIMIT = 1_000
      # Longest logged path or feed name kept whole. Signed feed tokens are redacted to a short placeholder
      # before this applies, and static feed names are bounded by a file name (255 bytes) plus a slash and
      # an extension, so every legitimate value fits; anything longer is cut and marked.
      VALUE_LIMIT = 300
      TRUNCATION_MARK = '...[truncated]'
      URL_PATTERN = %r{https?://[^\s"'<>]+}i

      class << self
        # @param path [String, nil]
        # @return [String, nil]
        def sanitize_path(path)
          return if path.nil?

          path = scrub(path)
          return truncate(path) if Routes::ApiV1::FeedRoutes.customize_path?(path)

          truncate(redact_feed_token(path))
        end

        # Valid UTF-8 text: invalid or binary bytes become +?+ so matching and JSON encoding never raise.
        #
        # @param value [Object]
        # @return [String]
        def scrub(value) = value.to_s.dup.force_encoding(Encoding::UTF_8).scrub('?')

        # Bounds a logged value to {VALUE_LIMIT} characters and marks the cut.
        #
        # @param value [Object]
        # @return [String]
        def truncate(value)
          value = scrub(value)
          return value if value.length <= VALUE_LIMIT

          "#{value[0, VALUE_LIMIT]}#{TRUNCATION_MARK}"
        end

        # Redacts embedded URLs and optionally truncates free-form log text.
        #
        # @param text [Object]
        # @param limit [Integer, nil]
        # @return [String]
        def sanitize_text(text, limit: nil)
          sanitized = scrub(text).gsub(URL_PATTERN) { redacted_url(it) }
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
          in String if BOUNDED_KEYS.include?(key.to_s) then sanitize_bounded(key, value)
          else
            return sanitize_url(value) if url_key?(key)
            return sanitize_path(value) if path_key?(key)

            value
          end
        end

        # @param key [Object]
        # @param value [String]
        # @return [String]
        def sanitize_bounded(key, value) = key.to_s == 'feed_name' ? sanitize_feed_name(value) : truncate(value)

        # A static feed name is a request path without its leading slash, so a token route is redacted like a path.
        #
        # @param name [String]
        # @return [String]
        def sanitize_feed_name(name)
          text = scrub(name)
          redacted = redact_feed_token("/#{text}")
          truncate(redacted == "/#{text}" ? text : redacted)
        end

        # Replaces a feed token, and anything after it, with a placeholder; a known extension stays.
        #
        # @param path [String]
        # @return [String]
        def redact_feed_token(path)
          return path.sub(FEED_TOKEN_ROUTE, '/api/v1/feeds/[REDACTED]\2') if FEED_TOKEN_ROUTE.match?(path)

          path.sub(FEED_TOKEN_PREFIX, '/api/v1/feeds/[REDACTED]')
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
