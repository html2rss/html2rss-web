# frozen_string_literal: true

require 'timeout'
require 'net/http'
require 'async'
require 'httpx'

module Html2rss
  module Web
    ##
    # Classifies exception chains into immutable HTTP error decisions and telemetry diagnostics.
    #
    # Acts as the single source of truth for error-to-HTTP mapping across both
    # XML feed and JSON API endpoints.
    module ErrorClassifier
      QUEUE_OR_BOOT_PHASES = Set['queue', 'boot'].freeze

      # Wall-clock / transport timeouts become {Decisions::GATEWAY_TIMEOUT} (or capacity {Decisions::SERVICE_UNAVAILABLE}).
      TIMEOUT_ERRORS = [
        Timeout::Error, Errno::ETIMEDOUT, Async::TimeoutError, HTTPX::TimeoutError
      ].freeze

      # Non-timeout transport failures become an internal network decision when unclassified.
      NETWORK_ERRORS = [
        SocketError, EOFError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH,
        HTTPX::ConnectionError, HTTPX::TLSError,
        ::Html2rss::RequestService::ConnectionFailed
      ].freeze

      # Gem errors raised for invalid user-supplied values (config options, URLs).
      CLIENT_VALIDATION_ERRORS = [::Html2rss::InvalidOption, ::Html2rss::Url::InvalidUrlError].freeze

      # NoFeedItemsExtracted surfaces that stay Decisions::EXTRACTION_EMPTY but must not be cached.
      SHELL_EMPTY_CATEGORIES = Set[:app_shell, :high_entropy_surface].freeze

      class << self
        # Returns an immutable HTTP decision for any error.
        #
        # @param error [Exception]
        # @return [Decision]
        def classify(error)
          case error
          in DecidedError then error.decision
          else classify_special_error(error) || classify_http_error(error) || classify_unhandled_error(error)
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
          in BadRequestError | ForbiddenError then http_decision(error, Decisions::INPUT_META)
          in HealthCheckFailedError then http_decision(error,
                                                       Decisions::INPUT_META.merge(kind: 'server', next_action: 'none'))
          in HttpError then http_decision(error, Decisions::RETRY_META.merge(kind: transport_kind(error)))
          else nil
          end
        end

        # @param error [Exception]
        # @return [Decision, nil]
        def classify_special_error(error)
          chain = error_chain(error)
          if (no_items = chain.grep(NoFeedItemsExtracted).first)
            return empty_items_decision(no_items)
          end
          return Decisions::BLOCKED_SURFACE if chain.any?(RequestService::BlockedSurfaceDetected)
          return Decisions::SCRAPER_UNAVAILABLE if chain.any?(RequestService::BotasaurusConnectionFailed)
          return Decisions::PRIVATE_NETWORK_DENIED if chain.any?(RequestService::PrivateNetworkDenied)

          client_validation_decision(chain) || timeout_decision(chain)
        end

        # Gem rejections of caller-supplied values pass the gem message through as a 400.
        #
        # @param chain [Array<Exception>]
        # @return [Decision, nil]
        def client_validation_decision(chain)
          invalid = chain.find { |err| kind_of_any?(err, CLIENT_VALIDATION_ERRORS) }
          Decision.of(400, 'BAD_REQUEST', invalid.message, **Decisions::INPUT_META) if invalid
        end

        # @param no_items [Html2rss::NoFeedItemsExtracted]
        # @return [Decision]
        def empty_items_decision(no_items)
          case no_items.surface_category
          when :blocked_surface then Decisions::BLOCKED_SURFACE
          when SHELL_EMPTY_CATEGORIES then Decisions::EXTRACTION_EMPTY_UNCACHEABLE
          else Decisions::EXTRACTION_EMPTY
          end
        end

        # @param chain [Array<Exception>]
        # @return [Decision, nil]
        def timeout_decision(chain)
          timed_out = chain.grep(RequestService::RequestTimedOut).first
          return Decisions::SERVICE_UNAVAILABLE if timed_out && QUEUE_OR_BOOT_PHASES.include?(timed_out.timeout_phase)

          Decisions::GATEWAY_TIMEOUT if timed_out || chain.any? { kind_of_any?(it, TIMEOUT_ERRORS) }
        end

        # @param error [Exception]
        # @return [Decision]
        def classify_unhandled_error(error)
          network_error?(error) ? Decisions::INTERNAL_NETWORK_ERROR : Decisions::INTERNAL_SERVER_ERROR
        end

        # @param error [HttpError]
        # @param meta [Hash{Symbol=>Object}]
        # @return [Decision]
        def http_decision(error, meta)
          message = error.message
          message = error.class::DEFAULT_MESSAGE if message.empty? || message == error.class.name
          Decision.of(error.status, error.code, message, **meta)
        end

        # @param error [Exception]
        # @return [String]
        def transport_kind(error) = network_error?(error) ? 'network' : 'server'

        # @param error [Exception]
        # @return [Boolean]
        def network_error?(error)
          error_chain(error).any? { kind_of_any?(it, NETWORK_ERRORS) }
        end

        # @param error [Exception]
        # @param classes [Array<Class>]
        # @return [Boolean]
        def kind_of_any?(error, classes) = classes.any? { error.is_a?(it) }
      end
    end
  end
end
