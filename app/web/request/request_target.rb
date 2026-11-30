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
      RATE_LIMIT_EXEMPT = %r{\A(?:/|/assets/.*|#{API_ROOT_PATH}/health(?:/.*)?)\z}

      # @param path [String]
      # @return [Boolean]
      def self.api_path?(path) = path.start_with?(API_ROOT_PATH)

      # @param path [String] cleaned request path
      # @return [Boolean] true for the root, static assets and health probes
      def self.rate_limit_exempt?(path) = RATE_LIMIT_EXEMPT.match?(path)
    end
  end
end
