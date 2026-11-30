# frozen_string_literal: true

require 'rack/request'
require 'rack/response'
require 'rack/utils'

module Html2rss
  module Web
    ##
    # Rack middleware providing IP-based rate limiting with fiber-native tracking,
    # automated pruning, and standardized 429 error formatting.
    class RateLimiter
      # Root, static assets and health checks are never rate limited.
      BYPASS = %r{\A(?:/|/assets/.*|/api/v1/health(?:/.*)?)\z}

      ##
      # Encapsulates timestamp tracking and rate limit logic for a single client IP.
      class RequestTrack
        # @return [Array<Integer>]
        attr_reader :timestamps
        private :timestamps

        def initialize
          @timestamps = []
        end

        # Records request time, prunes old timestamps, and checks if limit is exceeded.
        #
        # @param now [Integer]
        # @param window_seconds [Integer]
        # @param max_requests [Integer]
        # @return [Array<(Boolean, Integer)>] limit exceeded flag and retry_after seconds.
        def record_and_check_limit(now, window_seconds, max_requests)
          expire(now - window_seconds)
          return admit(now) if @timestamps.size < max_requests

          [true, [1, @timestamps.first + window_seconds - now].max]
        end

        # Prunes expired timestamps and deletes the key from history if empty.
        #
        # @param window_start [Integer]
        # @param history [Hash]
        # @param key [String]
        # @return [void]
        def prune(window_start, history, key)
          expire(window_start)
          history.delete(key) if @timestamps.empty?
        end

        private

        # @param window_start [Integer]
        # @return [void]
        def expire(window_start)
          @timestamps.reject! { it < window_start }
        end

        # @param now [Integer]
        # @return [Array<(Boolean, Integer)>]
        def admit(now)
          @timestamps << now
          [false, 0]
        end
      end

      # @param app [#call]
      def initialize(app)
        @app = app
        @history = {}
        @last_pruned = 0
      end

      # @param env [Hash]
      # @return [Array<(Integer, Hash, #each)>]
      def call(env)
        return @app.call(env) unless Flags.rate_limit_enabled?

        request = Rack::Request.new(env)
        path = Rack::Utils.clean_path_info(request.path_info)
        retry_after = bypass?(path) ? nil : retry_after_for(request.ip)

        retry_after ? reject(env, request, path, retry_after) : @app.call(env)
      end

      private

      # Records the request for the client and reports whether it must wait.
      #
      # @param client_key [String]
      # @return [Integer, nil] seconds to wait when the limit is exceeded.
      def retry_after_for(client_key)
        prune_history_if_needed
        track = (@history[client_key] ||= RequestTrack.new)
        limited, retry_after = track.record_and_check_limit(
          Time.now.to_i, Flags.rate_limit_window_seconds, Flags.rate_limit_max_requests
        )
        retry_after if limited
      end

      # Builds the 429 response, using the feed error format for feed-facing paths.
      #
      # @param env [Hash]
      # @param request [Rack::Request]
      # @param path [String]
      # @param retry_after [Integer]
      # @return [Array<(Integer, Hash, #each)>]
      def reject(env, request, path, retry_after)
        SecurityLogger.log_rate_limit_exceeded(request.ip, path, Flags.rate_limit_max_requests)
        env[RequestTarget::ENV_KEY] = RequestTarget::FEED if feed_facing?(path)

        response = Rack::Response.new
        response['Retry-After'] = retry_after.to_s
        response.write(ErrorResponder.respond(request:, response:, error: TooManyRequestsError.new))
        response.finish
      end

      # @param path [String]
      # @return [Boolean]
      def feed_facing?(path) = path.start_with?('/api/v1/feeds/') || !path.start_with?('/api/v1/')

      # Bypasses rate limiting for root, static assets, and health checks.
      #
      # @param path [String]
      # @return [Boolean]
      def bypass?(path) = BYPASS.match?(path)

      # Prunes inactive IP tracks when history grows too large.
      # Utilizes a time-based throttle to minimize CPU overhead.
      # Hard-caps the history size to prevent OOM.
      #
      # @return [void]
      def prune_history_if_needed
        now = Time.now.to_i
        size = @history.size

        if size > 20_000
          handle_overflow(now)
        elsif size > 1000 && (now - @last_pruned) > 10
          @last_pruned = now
          prune_all_expired(now)
        end
      end

      # Handles history map overflow by logging a security event and evicting entries.
      #
      # @param now [Integer]
      # @return [void]
      def handle_overflow(now)
        prune_all_expired(now)

        post_prune_size = @history.size
        return if post_prune_size <= 20_000

        SecurityLogger.log_suspicious_activity(
          'system',
          'rate_limiter_history_overflow',
          { size: post_prune_size, action: 'prune_to_limit' }
        )

        @history.keys.sample(post_prune_size - 10_000).each { |key| @history.delete(key) }
      end

      # Iterates over history and prunes inactive tracks.
      #
      # @param now [Integer]
      # @return [void]
      def prune_all_expired(now)
        window_start = now - Flags.rate_limit_window_seconds

        @history.each { |key, track| track.prune(window_start, @history, key) }
      end
    end
  end
end
