# frozen_string_literal: true

require 'async'

module Html2rss
  module Web
    ##
    # Classifies exception chains into immutable HTTP error decisions and telemetry diagnostics.
    #
    # Acts as the single source of truth for error-to-HTTP mapping across both
    # XML feed and JSON API endpoints. Core errors are mapped by their {Html2rss::Error#kind};
    # core translates raw transport errors into that hierarchy, so web lists no transport classes.
    module ErrorClassifier
      QUEUE_OR_BOOT_PHASES = Set['queue', 'boot'].freeze

      # NoItemsError surfaces that stay Decisions::EXTRACTION_EMPTY but must not be cached.
      SHELL_EMPTY_CATEGORIES = Set[:app_shell, :high_entropy_surface].freeze

      # Core error kinds whose decision depends on the error; see {Html2rss::ErrorKind}.
      CORE_KIND_HANDLERS = {
        empty: :empty_items_decision, timeout: :timeout_decision, config: :input_decision, invalid_url: :input_decision
      }.freeze
      # Core error kinds with one fixed decision. Kind +:other+ has none and stays an internal error.
      # Private-network denial is this instance's own policy, so it reads as a refusal, not a blocking
      # site; the Botasaurus scraper is this instance's dependency, so its outage is not the target's.
      CORE_KIND_DECISIONS = {
        blocked: Decisions::BLOCKED_SURFACE, private_network: Decisions::PRIVATE_NETWORK_DENIED,
        connection: Decisions::UPSTREAM_UNREACHABLE, scraper_unavailable: Decisions::SCRAPER_UNAVAILABLE,
        upstream_status: Decisions::UPSTREAM_ERROR, budget: Decisions::FETCH_LIMIT_EXCEEDED,
        environment: Decisions::SCRAPER_UNCONFIGURED, unresolvable_host: Decisions::UNRESOLVABLE_HOST
      }.freeze

      class << self
        # Returns an immutable HTTP decision for any error.
        #
        # @param error [Exception]
        # @return [Decision]
        def classify(error)
          case error
          in DecidedError then error.decision
          in Rack::BadRequest then Decisions::MALFORMED_REQUEST
          else classify_special_error(error) || classify_http_error(error) || Decisions::INTERNAL_SERVER_ERROR
          end
        end

        # Walks +Exception#cause+ without following identity cycles.
        #
        # @param error [Exception, nil]
        # @return [Array<Exception>]
        def error_chain(error)
          chain = []
          while error && chain.none? { it.equal?(error) }
            chain << error
            error = error.cause
          end
          chain
        end

        private

        # @param error [Exception]
        # @return [Decision, nil]
        def classify_http_error(error)
          case error
          in TooManyRequestsError then http_decision(error, Decisions::RETRY_META.merge(kind: 'client'))
          in UnauthorizedError then http_decision(error, Decisions::AUTH_META)
          in SchemaInvalidError then http_decision(error, Decisions::INPUT_META.merge(issues: issues(error.report)))
          in BadRequestError | ForbiddenError | FeedRecreateRequiredError then http_decision(error, Decisions::INPUT_META)
          in HealthCheckFailedError then http_decision(error,
                                                       Decisions::INPUT_META.merge(kind: 'server', next_action: 'none'))
          in HttpError then http_decision(error, Decisions::RETRY_META.merge(kind: 'server'))
          else nil
          end
        end

        # The first core error on the cause chain decides by its kind; Async timeouts are web's own.
        #
        # @param error [Exception]
        # @return [Decision, nil]
        def classify_special_error(error)
          chain = error_chain(error)
          core = chain.grep(::Html2rss::Error).first
          return core_decision(core) if core

          Decisions::GATEWAY_TIMEOUT if chain.any?(Async::TimeoutError)
        end

        # @param error [Html2rss::Error]
        # @return [Decision, nil] nil for kind +:other+, which stays an internal error
        def core_decision(error)
          kind = error.kind
          handler = CORE_KIND_HANDLERS[kind]
          handler ? send(handler, error) : CORE_KIND_DECISIONS[kind]
        end

        # @param error [Html2rss::ConfigError]
        # @return [Decision] a 400 carrying core's message
        def input_decision(error) = Decision.of(400, 'BAD_REQUEST', error.message, **Decisions::INPUT_META)

        # @param error [Html2rss::NoItemsError]
        # @return [Decision]
        def empty_items_decision(error)
          case error.surface_category
          when :blocked_surface then Decisions::BLOCKED_SURFACE
          when SHELL_EMPTY_CATEGORIES then Decisions::EXTRACTION_EMPTY_UNCACHEABLE
          else Decisions::EXTRACTION_EMPTY
          end
        end

        # @param error [Html2rss::FetchError]
        # @return [Decision]
        def timeout_decision(error)
          QUEUE_OR_BOOT_PHASES.include?(error.timeout_phase) ? Decisions::SERVICE_UNAVAILABLE : Decisions::GATEWAY_TIMEOUT
        end

        # Core's issues on the wire: the rejected key path and core's sentence, nothing re-judged.
        #
        # @param report [Html2rss::Config::ValidationReport]
        # @return [Array<Hash{Symbol=>Object}>]
        def issues(report) = report.issues.map { { path: it.path.map(&:to_s), message: it.message } }

        # @param error [HttpError]
        # @param meta [Hash{Symbol=>Object}]
        # @return [Decision]
        def http_decision(error, meta)
          message = error.message
          message = error.class::DEFAULT_MESSAGE if message.empty? || message == error.class.name
          Decision.of(error.status, error.code, message, **meta)
        end
      end
    end
  end
end
