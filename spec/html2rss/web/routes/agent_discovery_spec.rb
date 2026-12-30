# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe Html2rss::Web::Routes::AgentDiscovery do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:https) { { 'HTTP_X_FORWARDED_PROTO' => 'https' } }
  let(:browser_accept) { 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8' }

  def same_origin_links(body) = body.scan(%r{\]\((https://example\.org[^)]*)\)}).flatten

  describe 'GET /llms.txt' do
    let(:api_lines) do
      api = 'https://example.org/api/v1'
      ['- [OpenAPI description](https://example.org/openapi.yaml): the contract for every `/api/v1` endpoint.',
       "- [API metadata](#{api}/): instance capabilities, such as whether feed creation is enabled.",
       "- [Extraction strategies](#{api}/strategies): the fetch strategies this instance offers.",
       "- [Feed catalog](#{api}/configs): curated feeds this instance serves.",
       "- [Liveness probe](#{api}/health/live): returns 200 while the instance runs."]
    end
    let(:tail) do
      <<~MARKDOWN

        ## Docs

        - [html2rss documentation](https://html2rss.github.io/): what html2rss does, self-hosting, and feed configs.
        - [Web API reference](https://html2rss.github.io/reference/web/api/): authentication, feed creation, and error codes.

        ## Optional

        - [Feed builder](https://example.org/): the interactive web app; needs JavaScript.
        - [llms.txt](https://example.org/llms.txt): this file.
      MARKDOWN
    end

    it 'serves the llmstxt.org shape with absolute https links', :aggregate_failures do
      get '/llms.txt', {}, https

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(last_response.body).to start_with("# html2rss-web\n\n> ")
      expect(last_response.body).to include('## When to use', '## API', '## Docs')
      expect(last_response.body).to include('](https://html2rss.github.io/)')
      expect(same_origin_links(last_response.body)).to include(
        'https://example.org/openapi.yaml', 'https://example.org/api/v1/', 'https://example.org/llms.txt'
      )
      expect(last_response.body).not_to include('](http://')
    end

    it 'links only same-origin surfaces that resolve' do
      get '/llms.txt', {}, https

      statuses = same_origin_links(last_response.body).to_h do |url|
        get URI(url).path, {}, https
        [url, last_response.status]
      end
      expect(statuses.values).to all(eq(200)), statuses.inspect
    end

    it 'asks caches to revalidate and varies on nothing', :aggregate_failures do
      get '/llms.txt', {}, https

      expect(last_response.headers['Cache-Control']).to eq('no-cache')
      expect(last_response.headers['Vary']).to be_nil
    end

    it 'lists every link section exactly', :aggregate_failures do
      get '/llms.txt', {}, https
      expect(last_response.body).to end_with("## API\n\n#{api_lines.join("\n")}\n#{tail}")

      ClimateControl.modify('CONFIG_CATALOG_ENABLED' => 'false') { get '/llms.txt', {}, https }
      expect(last_response.body).to end_with("## API\n\n#{(api_lines - [api_lines[3]]).join("\n")}\n#{tail}")
    end

    it 'omits the catalog link while the catalog is disabled' do
      ClimateControl.modify('CONFIG_CATALOG_ENABLED' => 'false') { get '/llms.txt' }

      expect(last_response.body).not_to include('/api/v1/configs')
    end
  end

  describe 'GET /' do
    it 'serves HTML with discovery links and Vary: Accept by default', :aggregate_failures do
      get '/', {}, { 'HTTP_ACCEPT' => browser_accept }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('text/html')
      expect(last_response.headers['Vary']).to include('Accept')
      expect(last_response.headers['Link']).to match(/rel="?(service-desc|describedby|api-catalog|service-doc)"?/)
      expect(last_response.headers['Link']).to include(
        '</openapi.yaml>; rel="service-desc"; type="application/yaml"',
        '<https://html2rss.github.io/reference/web/api/>; rel="service-doc"',
        '</llms.txt>; rel="alternate"; type="text/plain"'
      )
    end

    it 'asks caches to revalidate both variants and varies on Accept only', :aggregate_failures do
      ['text/html', 'text/markdown'].each do |accept|
        get '/', {}, https.merge('HTTP_ACCEPT' => accept)

        expect(last_response.headers['Cache-Control']).to eq('no-cache')
        expect(last_response.headers['Vary']).to eq('Accept')
      end
    end

    it 'passes the router to the index renderer' do
      renderer = ->(router) { "index:#{router.path_info}" }
      routed = Class.new(Roda) { route { |r| Html2rss::Web::Routes::AgentDiscovery.call(r, index_renderer: renderer) } }

      expect(Rack::MockRequest.new(routed.app).get('/').body).to eq('index:/')
    end

    it 'keeps HTML for wildcard and missing Accept headers', :aggregate_failures do
      get '/', {}, { 'HTTP_ACCEPT' => '*/*' }
      expect(last_response.headers['Content-Type']).to eq('text/html')

      get '/'
      expect(last_response.headers['Content-Type']).to eq('text/html')
    end

    it 'serves the llms.txt body as markdown for Accept: text/markdown', :aggregate_failures do
      get '/', {}, https.merge('HTTP_ACCEPT' => 'text/markdown')

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('text/markdown; charset=utf-8')
      expect(last_response.headers['Vary']).to include('Accept')
      expect(last_response.body).to start_with('# html2rss-web')
      expect(last_response.body).to include('https://example.org/openapi.yaml')
    end
  end

  describe 'unknown non-API paths' do
    it 'answers markdown that links llms.txt for Accept: text/markdown', :aggregate_failures do
      get '/no-such-page', {}, https.merge('HTTP_ACCEPT' => 'text/markdown')

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('text/markdown; charset=utf-8')
      expect(last_response.headers['Vary']).to include('Accept')
      expect(last_response.body).to include('(https://example.org/llms.txt)')
    end

    it 'answers the API error object for Accept: application/json', :aggregate_failures do
      get '/no-such-page.html', {}, { 'HTTP_ACCEPT' => 'application/json' }

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('application/json')
      expect(last_response.headers['Vary']).to include('Accept')
      expect(JSON.parse(last_response.body)).to include('success' => false, 'error' => hash_including('kind'))
    end

    it 'keeps the plain-text 404 for browsers', :aggregate_failures do
      get '/no-such-page', {}, { 'HTTP_ACCEPT' => browser_accept }

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(last_response.headers['Vary']).to include('Accept', 'Sec-Fetch-Dest')
      expect(last_response.body).to eq('Failed to generate feed: Not Found')
    end

    it 'answers a neutral plain-text 404 for a dotted path with plain Accept', :aggregate_failures do
      get '/.env', {}, { 'HTTP_ACCEPT' => 'text/plain' }

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(last_response.body).to eq('Not found')
    end

    it 'answers the API error object for a missing static feed with Accept: application/json', :aggregate_failures do
      get '/missing-feed', {}, { 'HTTP_ACCEPT' => 'application/json' }

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('application/json')
      expect(JSON.parse(last_response.body)).to include('success' => false, 'error' => hash_including('kind'))
    end

    it 'never lets a cache store a negotiated 404' do
      cache_controls = ['text/markdown', 'application/json', 'text/plain'].to_h do |accept|
        get '/no-such-page.html', {}, https.merge('HTTP_ACCEPT' => accept)
        [accept, last_response.headers['Cache-Control']]
      end

      expect(cache_controls.values).to all(include('no-store')), cache_controls.inspect
    end

    it 'does not vary the markdown 404 on Host' do
      get '/no-such-page.html', {}, https.merge('HTTP_ACCEPT' => 'text/markdown')

      expect(last_response.headers['Vary']).to eq('Accept')
    end

    it 'reports scanner paths as no error but keeps reporting missing feeds', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:emit)

      ['/.env', '/wp-login.php', '/x.html'].each { |path| get path }
      expect(Html2rss::Web::Observability).not_to have_received(:emit).with(hash_including(event_name: 'request.error'))

      get '/missing-feed'
      expect(Html2rss::Web::Observability).to have_received(:emit).with(hash_including(event_name: 'request.error'))
    end

    it 'keeps the JSON 404 under /api/v1' do
      get '/api/v1/no-such-endpoint', {}, { 'HTTP_ACCEPT' => 'text/markdown' }

      expect(last_response.headers['Content-Type']).to eq('application/json')
    end
  end

  describe 'robots.txt' do
    it 'opens the agent surfaces and signals content use', :aggregate_failures do
      get '/robots.txt'

      expect(last_response.body).to include(
        'Content-Signal: search=yes, ai-input=yes, ai-train=no',
        'Allow: /llms.txt', 'Allow: /openapi.yaml', 'Allow: /.well-known/', 'Disallow: /'
      )
    end
  end

  describe 'frontend/index.html' do
    let(:html) { File.read('frontend/index.html') }

    it 'declares the discovery links in its head', :aggregate_failures do
      expect(html).to include(
        '<link rel="service-desc" type="application/yaml" href="/openapi.yaml" />',
        '<link rel="service-doc" href="https://html2rss.github.io/reference/web/api/" />',
        '<link rel="alternate" type="text/plain" href="/llms.txt" />'
      )
    end

    it 'carries an h1 and at least 200 visible characters without JavaScript', :aggregate_failures do
      page = Nokogiri::HTML5(html)
      page.css('body script, body style').each(&:remove)

      expect(page.at_css('body h1')&.text.to_s.strip).not_to be_empty
      expect(page.at_css('body').text.squeeze(' ').strip.length).to be >= 200
    end
  end
end
