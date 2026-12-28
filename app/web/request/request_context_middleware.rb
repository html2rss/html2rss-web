# frozen_string_literal: true

require 'rack/request'
require 'securerandom'
require 'time'

module Html2rss
  module Web
    ##
    # Rack middleware that initializes request correlation context.
    class RequestContextMiddleware
      API_ROOT = RequestTarget::API_ROOT_PATH
      HEALTH_PATHS = Set["#{API_ROOT}/health", "#{API_ROOT}/health/live", "#{API_ROOT}/health/ready"].freeze
      FEED_RENDER_PATH = %r{\A#{Regexp.escape(RequestTarget::FEEDS_PATH)}/[^/]+\z}
      REQUEST_ID_FORMAT = Html2rss::RequestService::Context::REQUEST_ID_FORMAT

      # @param app [#call]
      def initialize(app)
        @app = app
      end

      # @param env [Hash]
      # @return [Array<(Integer, Hash, #each)>]
      def call(env)
        request = Rack::Request.new(env)
        context = build_context(request)
        env['html2rss.request_context'] = context
        RequestContext.set!(context)
        call_app_with_request_id(env, context.request_id)
      ensure
        RequestContext.clear!
      end

      private

      # Keeps an inbound +X-Request-Id+ that core forwards to the scraper (so a proxy's ID joins web, core and
      # scraper logs) and mints one otherwise; never passes any other client value on.
      #
      # @param request [Rack::Request]
      # @return [String] an ID matching core's request ID rule
      def request_id_for(request)
        incoming = request.get_header('HTTP_X_REQUEST_ID')
        return incoming if incoming.is_a?(String) && incoming.ascii_only? && REQUEST_ID_FORMAT.match?(incoming)

        SecureRandom.hex(8)
      end

      # Reads the query only: parsing the body here would fail on uploads the client cut short.
      #
      # @param request [Rack::Request]
      # @return [String, nil] nil when the query is absent, malformed, or not a single value
      def strategy_for(request)
        strategy = request.GET['strategy']
        LogSanitizer.truncate(strategy) if strategy.is_a?(String)
      rescue Rack::BadRequest
        nil
      end

      # @param path [String]
      # @param http_method [String]
      # @return [String]
      def route_group_for(path, http_method)
        return 'health' if HEALTH_PATHS.include?(path)

        case [http_method, path]
        in ['GET', ^("#{API_ROOT}/configs")] then 'catalog'
        in ['POST', ^(RequestTarget::FEEDS_PATH)] then 'feed_create'
        in ['POST', String] if Routes::ApiV1::FeedRoutes.customize_path?(path) then 'customize'
        in ['GET', String] if feed_render_path?(path) then 'feed_render'
        else 'static'
        end
      end

      # @param path [String]
      # @return [Boolean]
      def feed_render_path?(path)
        return !Routes::ApiV1::FeedRoutes.customize_path?(path) if FEED_RENDER_PATH === path

        !RequestTarget.api_path?(path) && Routes::FeedPages.feed_path?(path)
      end

      # @param request [Rack::Request]
      # @return [Html2rss::Web::RequestContext::Context]
      def build_context(request)
        path = LogSanitizer.scrub(request.path_info)
        http_method = request.request_method.to_s.upcase
        RequestContext::Context.new(
          request_id: request_id_for(request),
          path: LogSanitizer.sanitize_path(path),
          http_method:,
          route_group: route_group_for(path, http_method),
          actor: nil, strategy: strategy_for(request), started_at: Time.now.utc.iso8601,
          monotonic_start: Process.clock_gettime(Process::CLOCK_MONOTONIC)
        )
      end

      # @param env [Hash]
      # @param request_id [String]
      # @return [Array<(Integer, Hash, #each)>]
      def call_app_with_request_id(env, request_id)
        status, headers, body = @app.call(env)
        headers['X-Request-Id'] ||= request_id
        [status, headers, body]
      end
    end
  end
end
