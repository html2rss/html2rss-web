# frozen_string_literal: true

module Html2rss
  module Web
    module Routes
      ##
      # Agent discovery: +/llms.txt+, the root's +Link+ header and markdown variant, and the markdown 404 body.
      #
      # Each document is built from the request's base URL, so every self-hosted instance describes itself.
      # Signed feed URLs and tokens never appear here.
      module AgentDiscovery
        LLMS_PATH = '/llms.txt'
        OPENAPI_PATH = '/openapi.yaml'
        DOCS_URL = 'https://html2rss.github.io/'
        API_DOCS_URL = "#{DOCS_URL}reference/web/api/".freeze
        HTML_MEDIA_TYPE = 'text/html'
        MARKDOWN_MEDIA_TYPE = 'text/markdown'
        MARKDOWN_CONTENT_TYPE = "#{MARKDOWN_MEDIA_TYPE}; charset=utf-8".freeze
        REVALIDATE = 'no-cache'

        # RFC 8288 targets stay path-absolute, so a proxy's Host never lands in the header.
        LINK_HEADER = [
          "<#{OPENAPI_PATH}>; rel=\"service-desc\"; type=\"application/yaml\"",
          "<#{API_DOCS_URL}>; rel=\"service-doc\"",
          "<#{LLMS_PATH}>; rel=\"alternate\"; type=\"text/plain\""
        ].join(', ').freeze

        class << self
          # Mounts the negotiated root page and +/llms.txt+.
          #
          # @param router [Roda::RodaRequest]
          # @param index_renderer [#call] renders the HTML index page
          # @return [void]
          def call(router, index_renderer:)
            router.root { render_root(router, index_renderer) }
            router.get('llms.txt') { render_llms_txt(router, Feeds::FormatNegotiation::TEXT_PLAIN_CONTENT_TYPE) }
          end

          # Renders the markdown 404 body that points agents at +/llms.txt+.
          #
          # @param request [Rack::Request]
          # @param response [Rack::Response]
          # @return [String]
          def render_not_found(request, response)
            response['Content-Type'] = MARKDOWN_CONTENT_TYPE
            <<~MARKDOWN
              # Not found

              This html2rss-web instance has no page at this path.
              Start from [llms.txt](#{request.base_url}#{LLMS_PATH}) for its API and documentation.
            MARKDOWN
          end

          private

          # @param router [Roda::RodaRequest]
          # @param index_renderer [#call]
          # @return [String]
          def render_root(router, index_renderer)
            response = router.response
            response['Link'] = LINK_HEADER
            response['Cache-Control'] = REVALIDATE
            Feeds::Renderer.vary(response, 'Accept')
            preferred = Feeds::FormatNegotiation.preferred_media_type(router, [HTML_MEDIA_TYPE, MARKDOWN_MEDIA_TYPE])
            return index_renderer.call(router) if preferred == HTML_MEDIA_TYPE

            render_llms_txt(router, MARKDOWN_CONTENT_TYPE)
          end

          # @param router [Roda::RodaRequest]
          # @param content_type [String]
          # @return [String]
          def render_llms_txt(router, content_type)
            router.response['Content-Type'] = content_type
            # Bodies carry the request's base URL, so caches revalidate instead of serving another Host's copy.
            router.response['Cache-Control'] = REVALIDATE
            llms_txt(router.base_url)
          end

          # @param base_url [String]
          # @return [String]
          def llms_txt(base_url)
            <<~MARKDOWN
              # html2rss-web

              > This html2rss-web instance turns websites into RSS 2.0 and JSON Feed subscriptions through a JSON API under `/api/v1`, described by an OpenAPI document.

              The interactive feed builder at the root needs JavaScript; the API does not. Creating a feed (`POST /api/v1/feeds`) needs a bearer token from the instance operator and returns a feed URL that carries a signed token, so keep that URL private. Call the API metadata endpoint first: it says whether this instance accepts new feeds.

              ## When to use

              - A person wants to follow a website that publishes no RSS, Atom or JSON feed.
              - An agent needs a pollable feed URL for new articles on a page.
              - A site already publishes a feed: subscribe to that feed directly instead.

              ## API

              #{api_links(base_url).join("\n")}

              ## Docs

              - [html2rss documentation](#{DOCS_URL}): what html2rss does, self-hosting, and feed configs.
              - [Web API reference](#{API_DOCS_URL}): authentication, feed creation, and error codes.

              ## Optional

              - [Feed builder](#{base_url}/): the interactive web app; needs JavaScript.
              - [llms.txt](#{base_url}#{LLMS_PATH}): this file.
            MARKDOWN
          end

          # @param base_url [String]
          # @return [Array<String>]
          def api_links(base_url)
            api = "#{base_url}#{RequestTarget::API_ROOT_PATH}"
            [
              "- [OpenAPI description](#{base_url}#{OPENAPI_PATH}): the contract for every `/api/v1` endpoint.",
              "- [API metadata](#{api}/): instance capabilities, such as whether feed creation is enabled.",
              "- [Extraction strategies](#{api}/strategies): the fetch strategies this instance offers.",
              (if Flags.config_catalog_enabled?
                 "- [Feed catalog](#{api}/configs): curated feeds this instance serves."
               end),
              "- [Liveness probe](#{api}/health/live): returns 200 while the instance runs."
            ].compact
          end
        end
      end
    end
  end
end
