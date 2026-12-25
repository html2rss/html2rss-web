# frozen_string_literal: true

module Html2rss
  module Web
    module ErrorClassifier
      ##
      # Carries an already-computed {Decision} through raise to {ErrorResponder}.
      class DecidedError < StandardError
        # @return [Decision]
        attr_reader :decision
        # @return [Diagnostics]
        attr_reader :diagnostics
        # @return [String, nil] class of the failure the decision was made for; internal observability only
        attr_reader :source_error_class
        # @return [String, nil] message of that failure; internal observability only
        attr_reader :source_error_message

        # @param decision [Decision]
        # @param diagnostics [Diagnostics]
        # @param source_error_class [String, nil]
        # @param source_error_message [String, nil]
        def initialize(decision, diagnostics: Diagnostics::EMPTY, source_error_class: nil, source_error_message: nil)
          @decision = decision
          @diagnostics = diagnostics
          @source_error_class = source_error_class
          @source_error_message = source_error_message
          super(decision.message)
        end
      end
    end
  end
end
