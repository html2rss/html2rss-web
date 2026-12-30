# frozen_string_literal: true

require 'roda'
require 'json'
require 'base64'

require 'html2rss'
require_relative 'app/web/boot'

ENV['RACK_ENV'] == 'development' ? Html2rss::Web::Boot.setup_reloading! : Html2rss::Web::Boot.setup!
Html2rss::Web::Boot::Setup.call!

# Rack ships no mapping for .webmanifest; Roda's public plugin would serve it as text/plain.
Rack::Mime::MIME_TYPES['.webmanifest'] ||= 'application/manifest+json'

module Html2rss
  module Web
    DEFAULT_HEADERS = {
      'X-Content-Type-Options' => 'nosniff',
      'X-XSS-Protection' => '1; mode=block',
      'X-Frame-Options' => 'SAMEORIGIN',
      'X-Permitted-Cross-Domain-Policies' => 'none',
      'Referrer-Policy' => 'strict-origin-when-cross-origin',
      'Permissions-Policy' => 'geolocation=(), microphone=(), camera=()',
      'Cross-Origin-Embedder-Policy' => 'require-corp',
      'Cross-Origin-Opener-Policy' => 'same-origin',
      'Cross-Origin-Resource-Policy' => 'same-origin',
      'X-DNS-Prefetch-Control' => 'off',
      'X-Download-Options' => 'noopen'
    }.freeze

    ##
    # Roda app serving RSS feeds via html2rss
    class App < Roda
      FALLBACK_HTML = <<~HTML
        <!DOCTYPE html>
        <html>
          <head>
            <title>html2rss-web</title>
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta name="robots" content="noindex,nofollow">
          </head>
          <body>
            <h1>html2rss-web</h1>
            <p>Convert websites to RSS feeds</p>
            <p>API available at <a href="/api/v1"><code>/api/v1</code></a></p>
          </body>
        </html>
      HTML
      FRONTEND_DIST_PATH = 'frontend/dist'
      FRONTEND_DIST_INDEX_PATH = File.join(FRONTEND_DIST_PATH, 'index.html')
      FRONTEND_SOURCE_INDEX_PATH = 'frontend/index.html'
      def self.development? = RuntimeEnv.development?

      def development? = self.class.development?

      # @param error [Exception]
      # @return [Boolean] whether nothing maps the error to an expected HTTP outcome
      def unclassified?(error) = !error.is_a?(HttpError) && ErrorClassifier.classify(error).status == 500
      opts.merge!(check_dynamic_arity: false, check_arity: :warn)
      use RequestContextMiddleware
      use RateLimiter

      plugin :content_security_policy do |csp|
        csp.default_src :none
        csp.style_src :self
        csp.script_src :self
        csp.connect_src :self
        csp.img_src :self
        csp.font_src :self
        csp.form_action :self
        csp.base_uri :none
        if development?
          csp.frame_ancestors 'http://localhost:*', 'https://localhost:*',
                              'http://127.0.0.1:*', 'https://127.0.0.1:*'
        else
          csp.frame_ancestors :none
        end
        csp.frame_src :self
        csp.object_src :none
        csp.media_src :none
        csp.manifest_src :self
        csp.worker_src :none
        csp.child_src :none
        csp.block_all_mixed_content
      end
      plugin :default_headers, DEFAULT_HEADERS

      plugin :json_parser
      plugin :static,
             ['/assets'],
             root: FRONTEND_DIST_PATH,
             headers: { 'Cache-Control' => 'public, max-age=31536000, immutable' }
      plugin :public
      plugin :head
      plugin :not_allowed
      plugin :exception_page
      # Development shows the exception page only for errors nothing classifies (a 500); expected outcomes
      # such as a core fetch timeout keep their JSON envelope so the frontend can handle them.
      plugin :error_handler do |error|
        next exception_page(error) if development? && unclassified?(error)

        ErrorResponder.respond(request: request, response: response, error: error)
      end

      route do |r|
        if r.ssl?
          response['Strict-Transport-Security'] = 'max-age=31536000; includeSubDomains; preload'
          content_security_policy(&:upgrade_insecure_requests)
        end

        r.public

        Routes::ApiV1.call(r)
        Routes::AgentDiscovery.call(r, index_renderer: ->(_router) { render_index_page })
        Routes::FeedPages.call(r)
      end

      private

      def render_index_page
        index_path = index_page_path
        return File.read(index_path) if index_path

        FALLBACK_HTML
      end

      def index_page_path
        return FRONTEND_DIST_INDEX_PATH if File.exist?(FRONTEND_DIST_INDEX_PATH)

        FRONTEND_SOURCE_INDEX_PATH if development? && File.exist?(FRONTEND_SOURCE_INDEX_PATH)
      end
    end
  end
end
