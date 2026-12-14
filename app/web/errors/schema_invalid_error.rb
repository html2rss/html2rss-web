# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # HTTP 400 for client input core's config schema rejected. Carries the gem report so the
    # error envelope can name each rejected key without web re-validating.
    class SchemaInvalidError < BadRequestError
      # @return [Html2rss::Config::ValidationReport]
      attr_reader :report

      # @param report [Html2rss::Config::ValidationReport]
      def initialize(report)
        @report = report
        super(report.to_s)
      end
    end
  end
end
