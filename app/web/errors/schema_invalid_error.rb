# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # HTTP 400 for client config the gem schema rejected. Carries core's report so the API can place
    # each issue on its field without re-validating.
    class SchemaInvalidError < BadRequestError
      # @return [Html2rss::Config::ValidationReport]
      attr_reader :report

      # @param report [Html2rss::Config::ValidationReport]
      def initialize(report)
        @report = report
        super
      end

      # @return [Array<Hash{Symbol=>String}>] each issue's dotted config path and core's message
      def issues = report.issues.map { { path: it.path.join('.'), message: it.message } }
    end
  end
end
