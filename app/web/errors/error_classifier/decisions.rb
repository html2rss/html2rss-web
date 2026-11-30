# frozen_string_literal: true

module Html2rss
  module Web
    module ErrorClassifier
      ##
      # Closed catalogue of HTTP error {Decision}s and their shared meta presets.
      #
      # {ErrorClassifier} owns choosing a decision; this module owns what each decision says.
      module Decisions
        AUTH_META = { kind: 'auth', retryable: false, next_action: 'enter_token', retry_action: 'none' }.freeze
        INPUT_META = { kind: 'input', retryable: false, next_action: 'correct_input', retry_action: 'none' }.freeze
        RETRY_META = { retryable: true, next_action: 'retry', retry_action: 'primary' }.freeze

        EXTRACTION_EMPTY = Decision.of(
          422, 'EXTRACTION_EMPTY',
          'We could not extract feed items from this page yet. Try a more specific listing URL or explicit selectors.',
          cacheable: true, **INPUT_META
        )

        # Shell / high-entropy empties stay a plain 422 but must not be stored.
        EXTRACTION_EMPTY_UNCACHEABLE = EXTRACTION_EMPTY.with(cacheable: false)

        # Anti-bot challenge surfaces deterministically block automated fetches for this IP;
        # cacheable: true avoids hammering challenge endpoints during the feed TTL.
        BLOCKED_SURFACE = Decision.of(
          422, 'BLOCKED_SURFACE', 'This site blocked automated access. Try another URL or site.',
          cacheable: true, **INPUT_META
        )

        SCRAPER_UNAVAILABLE = Decision.of(503, 'SCRAPER_UNAVAILABLE', 'Feed fetching is temporarily unavailable.',
                                          kind: 'server', **RETRY_META)

        SERVICE_UNAVAILABLE = Decision.of(
          503, 'SERVICE_UNAVAILABLE', 'The server is too busy or the request timed out.', kind: 'server', **RETRY_META
        )

        GATEWAY_TIMEOUT = Decision.of(504, 'GATEWAY_TIMEOUT', 'The target website took too long to respond.',
                                      kind: 'network', **RETRY_META)

        INTERNAL_SERVER_ERROR = Decision.of(500, 'INTERNAL_SERVER_ERROR', 'Internal Server Error',
                                            kind: 'server', **RETRY_META)

        INTERNAL_NETWORK_ERROR = INTERNAL_SERVER_ERROR.with(kind: 'network')

        PRIVATE_NETWORK_DENIED = Decision.of(
          403, 'FORBIDDEN', 'Requests to private or loopback networks are forbidden.', cacheable: true, **INPUT_META
        )
      end
    end
  end
end
