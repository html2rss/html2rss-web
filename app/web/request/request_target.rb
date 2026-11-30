# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Request-scoped response target metadata used by routing and error handling.
    module RequestTarget
      ENV_KEY = 'html2rss.request_target'

      API = :api
      FEED = :feed

      API_ROOT_PATH = '/api/v1'
      FEEDS_PATH = "#{API_ROOT_PATH}/feeds".freeze
      # Root, static assets and health probes are never rate limited.
      RATE_LIMIT_EXEMPT = %r{\A(?:/|/assets/.*|#{Regexp.escape(API_ROOT_PATH)}/health(?:/.*)?)\z}

      # @param path [String]
      # @return [Boolean]
      def self.api_path?(path) = path.start_with?(API_ROOT_PATH)
    end
  end
end
