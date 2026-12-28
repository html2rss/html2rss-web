# frozen_string_literal: true

require 'async'
require 'async/notification'
require 'digest'
require 'time'

module Html2rss
  module Web
    module Feeds
      ##
      # Fiber-native cache for canonical feed results.
      module Cache
        ENTRIES = {} # rubocop:disable Style/MutableConstant
        IN_FLIGHT = {} # rubocop:disable Style/MutableConstant
        private_constant :ENTRIES, :IN_FLIGHT

        # +stale_until+ ends the one-TTL window in which an +:ok+ entry may stand in for a server-error refetch.
        Entry = Data.define(:result, :expires_at, :stale_until)

        # A finished fetch: its +result+, plus the last good copy each caller may take instead when it allows stale.
        Outcome = Data.define(:result, :stale)
        private_constant :Outcome

        DEFAULT_TTL_SECONDS = 3600

        ##
        # Coordinates in-flight fiber coalescing for identical cache keys.
        class InFlight
          def initialize
            @notification = Async::Notification.new
          end

          # @return [Object]
          def wait
            @notification.wait unless @completed
            raise @error if @error

            @result
          end

          # @param result [Object]
          # @return [void]
          def success!(result)
            @result = result
            @completed = true
            @notification.signal
          end

          # @param error [Exception]
          # @return [void]
          def failure!(error)
            @error = error
            @completed = true
            @notification.signal
          end
        end
        private_constant :InFlight

        class << self
          # Converts feed-provided minutes to seconds with a safe fallback.
          #
          # @param value [Object] TTL in minutes-like form.
          # @param default [Integer] seconds used when value is missing or non-positive.
          # @return [Integer] positive cache TTL in seconds.
          def seconds_from_minutes(value, default: DEFAULT_TTL_SECONDS)
            minutes = value.to_i
            return default unless minutes.positive?

            minutes * 60
          end

          # Callers that pass +stale_if_error+ get the last good copy (+cache_status: :stale+) when the refetch of an
          # expired entry returns a server error within one TTL after expiry. Each caller decides for itself, so a
          # coalesced waiter that does not allow stale still gets the error.
          #
          # @param key [String]
          # @param ttl_seconds [Integer]
          # @param stale_if_error [Boolean] whether this caller accepts the last good copy on a server error
          # @yieldreturn [Contracts::RenderResult] stored only when it is +cacheable?+
          # @return [Contracts::RenderResult]
          # :reek:BooleanParameter
          def fetch(key, ttl_seconds:, stale_if_error: false, &)
            entry = ENTRIES[key]
            return entry.result if fresh?(entry)

            job = IN_FLIGHT[key]
            outcome = job ? coalesced(job.wait) : execute_fetch(key, ttl_seconds, entry, &)
            serve(key, outcome, stale_if_error)
          end

          # @param reason [String]
          # @return [nil]
          def clear!(reason: 'manual')
            ENTRIES.clear
            IN_FLIGHT.clear
            Observability.success('cache.lifecycle', component: 'feeds_cache', event: 'clear', reason:)
            nil
          end

          private

          # @param entry [Entry, nil]
          # @return [Boolean]
          def fresh?(entry)
            entry && Time.now < entry.expires_at
          end

          def write_entry(key, ttl_seconds, result)
            prune_if_needed
            ttl = normalize_ttl(ttl_seconds)
            expires_at = Time.now + ttl
            ENTRIES[key] =
              Entry.new(result: result.with(cache_status: :hit), expires_at:, stale_until: expires_at + ttl)
            Observability.success('cache.lifecycle', component: 'feeds_cache', event: 'write', key_hash: key_hash(key))
          end

          # Prunes expired entries first. If still over the max limit, prunes entries expiring soonest.
          #
          # @return [void]
          def prune_if_needed
            max = Flags.feeds_cache_max_size
            return if ENTRIES.size < max

            prune_expired
            prune_excess(max) if ENTRIES.size >= max
          end

          def prune_expired
            now = Time.now
            ENTRIES.delete_if { |_k, v| now >= v.stale_until }
          end

          def execute_fetch(key, ttl_seconds, entry) # rubocop:disable Metrics/MethodLength
            job = IN_FLIGHT[key] = InFlight.new
            begin
              result = yield
              write_entry(key, ttl_seconds, result) if result.cacheable?
              outcome = Outcome.new(result:, stale: stale_copy(entry, result))
              job.success!(outcome)
              outcome
            rescue Exception => error # rubocop:disable Lint/RescueException -- Async::Stop inherits from Exception
              job.failure!(error)
              raise
            ensure
              IN_FLIGHT.delete(key)
            end
          end

          # A waiter shares the leader's fetch but did not run it, so its copy reads +:coalesced+.
          #
          # @param outcome [Outcome]
          # @return [Outcome]
          def coalesced(outcome) = outcome.with(result: outcome.result.with(cache_status: :coalesced))

          # @param entry [Entry, nil] the entry the refetch replaces
          # @param result [Contracts::RenderResult] the refetch
          # @return [Contracts::RenderResult, nil] the last good copy, when the refetch is a server error in the window
          def stale_copy(entry, result)
            return unless entry && result.server_error?

            good = entry.result
            good.with(cache_status: :stale) if good.status == :ok && Time.now < entry.stale_until
          end

          # @param key [String]
          # @param outcome [Outcome]
          # @param stale_if_error [Boolean]
          # @return [Contracts::RenderResult]
          def serve(key, outcome, stale_if_error)
            stale = outcome.stale
            return outcome.result unless stale_if_error && stale

            Observability.emit(
              event_name: 'cache.lifecycle', outcome: 'success', level: :warn,
              details: { component: 'feeds_cache', event: 'stale_served', key_hash: key_hash(key),
                         error_code: outcome.result.decision.code }
            )
            stale
          end

          def prune_excess(max)
            excess = [ENTRIES.size - (max * 9 / 10), 0].max
            entries_by_expiration.first(excess).each { |pair| ENTRIES.delete(pair.first) }
          end

          def entries_by_expiration
            ENTRIES.sort_by { |_k, v| v.expires_at }
          end

          # @param ttl_seconds [Integer]
          # @return [Integer]
          def normalize_ttl(ttl_seconds)
            seconds = ttl_seconds.to_i
            seconds.positive? ? seconds : DEFAULT_TTL_SECONDS
          end

          # @param key [String]
          # @return [String]
          def key_hash(key)
            Digest::SHA256.hexdigest(key)[0, 12]
          end
        end
      end
    end
  end
end
