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

        # Rack could not parse the request, such as a query with broken percent-encoding.
        MALFORMED_REQUEST = Decision.of(400, 'BAD_REQUEST', 'The request is malformed.', **INPUT_META)

        EXTRACTION_EMPTY = Decision.of(
          422, 'EXTRACTION_EMPTY',
          'We found no items on this page. Try a page that lists them, such as a blog front page or an archive.',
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

        # The target site answered with a status or body that cannot become a feed (core kind +:upstream_status+).
        UPSTREAM_ERROR = Decision.of(502, 'UPSTREAM_ERROR', 'The target website returned a response we cannot use.',
                                     **INPUT_META)

        # The target site could not be reached (core kind +:connection+).
        UPSTREAM_UNREACHABLE = Decision.of(502, 'UPSTREAM_UNREACHABLE', 'The target website could not be reached.',
                                           kind: 'network', **RETRY_META)

        # The page exceeds a size, redirect or request budget (core kind +:budget+).
        FETCH_LIMIT_EXCEEDED = Decision.of(
          422, 'FETCH_LIMIT_EXCEEDED',
          'This page exceeds the fetch limits for size, redirects or requests. Try a more specific URL.',
          **INPUT_META
        )

        # The instance lacks a fetch dependency, such as the Botasaurus scraper (core kind +:environment+).
        SCRAPER_UNCONFIGURED = Decision.of(503, 'SCRAPER_UNCONFIGURED',
                                           'This instance is not configured to fetch this page.',
                                           kind: 'server', retryable: false, next_action: 'none', retry_action: 'none')

        # The target host cannot be looked up (core kind +:unresolvable_host+). Under Falcon's fiber scheduler every
        # failed lookup arrives as this kind, a resolver outage included, hence "or try again later". Only the system
        # resolver reports a temporary failure as +:connection+.
        UNRESOLVABLE_HOST = Decision.of(
          422, 'UNRESOLVABLE_HOST', 'That address could not be found. Check it for typos, or try again later.',
          **INPUT_META
        )

        PRIVATE_NETWORK_DENIED = Decision.of(
          403, 'FORBIDDEN', 'Requests to private or loopback networks are forbidden.', cacheable: true, **INPUT_META
        )
      end
    end
  end
end
