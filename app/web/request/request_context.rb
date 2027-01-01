# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Request-scoped context accessors for observability correlation.
    module RequestContext
      ##
      # Immutable request context model.
      # +monotonic_start+ is process-local timing state and is kept out of +context_hash+.
      Context = Data.define(
        :request_id, :path, :http_method, :route_group, :actor, :strategy, :started_at, :monotonic_start
      )

      class << self
        # @param context [Context]
        # @return [Context]
        def set!(context)
          # Fiber storage is inherited by child fibers/threads started during a request, on purpose:
          # it correlates their logs with the request. No app code starts work that outlives a request;
          # detached work would need its own context.
          Fiber[:request_context] = context
        end

        # @return [Context, nil]
        def current = Fiber[:request_context]

        # The ID web passes to core, which forwards it to the scraper; nil outside a request.
        #
        # @return [String, nil]
        def request_id = current&.request_id

        # @return [Hash{Symbol=>Object}]
        def current_h = current&.then { context_hash(it).compact } || {}

        # Elapsed request time in whole milliseconds, or nil outside a request.
        #
        # @return [Integer, nil]
        def elapsed_ms
          current&.monotonic_start&.then { ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - it) * 1000).round }
        end

        # @return [nil]
        def clear! = Fiber[:request_context] = nil

        # @param context [Context]
        # @return [Hash{Symbol=>Object}]
        def context_hash(context)
          {
            request_id: context.request_id,
            path: context.path,
            method: context.http_method,
            route_group: context.route_group,
            actor: context.actor,
            strategy: context.strategy,
            started_at: context.started_at
          }
        end
      end
    end
  end
end
