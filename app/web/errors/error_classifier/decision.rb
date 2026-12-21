# frozen_string_literal: true

module Html2rss
  module Web
    module ErrorClassifier
      ##
      # Immutable HTTP decision for a classified error.
      # +issues+ names the config keys core rejected, when it reported them.
      Decision = Data.define(
        :status, :code, :message, :kind, :cacheable, :retryable, :next_action, :retry_action, :issues
      ) do
        # Every other member stays required.
        #
        # @param issues [Array<Hash{Symbol=>Object}>, nil] wire-shaped +{ path:, message: }+ entries
        def initialize(issues: nil, **) = super

        # Builds an uncacheable-by-default decision from positional identity and keyword meta.
        #
        # @param status [Integer]
        # @param code [String]
        # @param message [String]
        # @param attrs [Hash{Symbol=>Object}] +cacheable+ (default +false+), kind, retryable, next_action, retry_action,
        #   issues
        # @return [Decision]
        def self.of(status, code, message, attrs = {}) = new(status:, code:, message:, cacheable: false, **attrs)

        # @return [Boolean] true for a server fault (status 500 and above)
        def server_error? = status >= 500

        # @return [Symbol] +:error+ for server faults, +:warn+ for client errors
        def log_level = server_error? ? :error : :warn

        # Maps <500 classified decisions to their empty RenderResult reason.
        #
        # @return [String]
        def empty_reason
          case code
          when ErrorClassifier::Decisions::BLOCKED_SURFACE.code then 'blocked_surface'
          when 'FORBIDDEN' then 'forbidden'
          when 'BAD_REQUEST' then 'invalid_input'
          else 'content_extraction_empty'
          end
        end
      end
    end
  end
end
