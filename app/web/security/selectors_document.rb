# frozen_string_literal: true

require 'json'

module Html2rss
  module Web
    ##
    # Gate for client-authored selectors before they are signed into, or read back from, a feed token.
    #
    # Only the selectors subtree is ever accepted; channel, headers and strategy stay server-owned.
    # {.parse} runs on create and again after the token signature verified, so a leaked signing
    # secret cannot widen what a token may execute.
    module SelectorsDocument
      ##
      # Raised when selectors fail gem schema validation. Carries the report so callers
      # can render issues without re-validating.
      class SchemaInvalid < BadRequestError
        # @return [Html2rss::Config::ValidationReport]
        attr_reader :report

        # @param report [Html2rss::Config::ValidationReport]
        def initialize(report)
          @report = report
          super(report.to_s)
        end
      end

      # Keeps the signed token inside practical feed-URL lengths.
      MAX_BYTES = 2_048
      # Placeholder channel so schema validation can judge the selectors subtree alone.
      VALIDATION_CHANNEL_URL = 'https://example.com/'
      private_constant :VALIDATION_CHANNEL_URL

      class << self
        ##
        # @param raw [Object] client or decoded-token selectors; nil or empty means none
        # @return [Hash{Symbol=>Object}, nil] validated selectors, nil when absent
        # @raise [Html2rss::Web::BadRequestError] when not an object, too large, or schema-invalid
        def parse(raw)
          return if absent?(raw)

          report, selectors = assess(raw)
          raise SchemaInvalid, report unless report.success?

          selectors
        end

        ##
        # Runs the one schema validation and returns its report, so callers can render a failure
        # as an outcome instead of an error.
        #
        # @param raw [Object] client selectors; nil or empty is judged as an empty selectors subtree
        # @return [Array(Html2rss::Config::ValidationReport, Hash{Symbol=>Object}, nil)] the gem report, and the
        #   selectors when they passed and are not empty
        # @raise [Html2rss::Web::BadRequestError] when not an object or too large
        def assess(raw)
          selectors = absent?(raw) ? {} : normalize(raw)
          report = Html2rss::Config.validate({ channel: { url: VALIDATION_CHANNEL_URL }, selectors: })
          [report, (selectors if report.success? && !selectors.empty?)]
        end

        private

        # @param raw [Object]
        # @return [Boolean]
        def absent?(raw)
          raw.nil? || raw == {}
        end

        # @param raw [Object]
        # @return [Hash{Symbol=>Object}]
        # @raise [Html2rss::Web::BadRequestError] when not an object or too large
        def normalize(raw)
          raise BadRequestError, 'selectors must be an object' unless raw.is_a?(Hash)

          Html2rss::HashUtil.deep_symbolize_keys(raw, context: 'selectors').tap { enforce_size!(it) }
        end

        # @param selectors [Hash{Symbol=>Object}]
        # @return [void]
        def enforce_size!(selectors)
          return if JSON.generate(selectors).bytesize <= MAX_BYTES

          raise BadRequestError, "selectors exceed #{MAX_BYTES} bytes"
        end
      end
    end
  end
end
