# frozen_string_literal: true

module Html2rss
  module Web
    module ErrorClassifier
      ##
      # Gem strategy attempts plus expanded transport telemetry for feed Observability / headers.
      Diagnostics = Data.define(
        :strategy_attempts, :request_id, :strategy_used, :render_ms, :error_category, :timeout_phase,
        :surface_category
      ) do
        # Every member is optional; +strategy_attempts+ defaults to an empty list, the rest to +nil+.
        #
        # @param attrs [Hash{Symbol=>Object}]
        def initialize(attrs = {}) = super(**members.to_h { [it, nil] }, strategy_attempts: [].freeze, **attrs)

        class << self
          # @return [Diagnostics]
          def empty = self::EMPTY

          # Digs strategy attempts, transport meta, timeout_phase and surface_category from the exception
          # cause chain via the gem's own diagnostics algorithm. Carried {DecidedError} diagnostics win
          # when non-empty.
          #
          # @param error [Exception, nil]
          # @return [Diagnostics]
          def from_error(error)
            return error.diagnostics if error.is_a?(DecidedError) && error.diagnostics != empty

            build(chain_diagnostics(ErrorClassifier.error_chain(error).grep(::Html2rss::Error)))
          end

          # @param attempts [Array<Hash>, nil]
          # @return [Diagnostics]
          def from_attempts(attempts) = build(::Html2rss::Error.diagnostics_from_attempts(attempts))

          private

          # @param gem_errors [Array<Html2rss::Error>]
          # @return [Hash{Symbol=>Object}]
          def chain_diagnostics(gem_errors)
            ::Html2rss::Error.diagnostics_from_attempts(
              gem_errors.filter_map(&:attempts).find(&:any?),
              transport_meta: gem_errors.filter_map(&:transport_meta).find(&:any?),
              timeout_phase: gem_errors.filter_map(&:timeout_phase).first,
              surface_category: gem_errors.filter_map(&:surface_category).first
            )
          end

          # @param fields [Hash{Symbol=>Object}]
          # @return [Diagnostics]
          def build(fields)
            found = new(**fields)
            found == empty ? empty : found
          end
        end

        # Sparse hash for Observability emit (omits blank fields).
        #
        # @return [Hash{Symbol=>Object}]
        def to_h = super.reject { |_, val| val.nil? || val == [] }
      end

      Diagnostics::EMPTY = Diagnostics.new.freeze
    end
  end
end
