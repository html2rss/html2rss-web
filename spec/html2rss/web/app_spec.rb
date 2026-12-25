# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'
require 'securerandom'

RSpec.describe Html2rss::Web::App do
  def json_feed_response_tuple
    [last_response.status, last_response.headers['Content-Type'], JSON.parse(last_response.body)]
  end

  def json_feed_error_tuple
    [
      last_response.status,
      last_response.headers['Content-Type'],
      last_response.body
    ]
  end

  def static_feed_json
    '{"version":"https://jsonfeed.org/version/1.1"}'
  end

  def stub_static_feed(rss_body: '<rss/>', json_body: static_feed_json, ttl: 180)
    allow(Html2rss::Web::LocalConfig).to receive(:find).and_return({ channel: { ttl: ttl } })

    stub_static_renderers(static_feed_result(ttl:), rss_body:, json_body:)
  end

  def static_feed_result(ttl:)
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: nil,
      ttl_seconds: Html2rss::Web::Feeds::Cache.seconds_from_minutes(ttl),
      cache_key: 'feed_result:spec',
      error_message: nil,
      empty_reason: nil
    )
  end

  def stub_static_renderers(result, rss_body:, json_body:)
    Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
    stub_feed_renderer(rss_body:, json_body:)
  end

  def static_service_error_result
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :error,
      payload: nil,
      ttl_seconds: 600,
      cache_key: 'feed_result:error',
      decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
      error_message: 'upstream timeout',
      empty_reason: nil
    )
  end

  def stub_static_service_error(feed_name)
    allow(Html2rss::Web::LocalConfig)
      .to receive(:find)
      .with(feed_name)
      .and_return({ channel: { ttl: 180 } })
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(static_service_error_result)
  end

  def service_error_response_tuple(path)
    get path
    [
      last_response.status,
      last_response.headers['Content-Type'],
      last_response.headers['Cache-Control'].split(',').map(&:strip).sort,
      last_response.body
    ]
  end

  it { expect(described_class).to be < Roda }

  context 'with Rack::Test', :aggregate_failures do
    include Rack::Test::Methods

    def app = described_class

    it 'serves the homepage with core security headers on plain HTTP' do
      get '/'

      expect(last_response).to be_ok
      expect(last_response.body).not_to include('html2rss-web API (development)')
      expect(last_response.headers['Content-Security-Policy']).to include("default-src 'none'")
      expect(last_response.headers['Content-Security-Policy']).to include("script-src 'self'")
      expect(last_response.headers['Content-Security-Policy']).to include("style-src 'self'")
      expect(last_response.headers['Content-Security-Policy']).not_to include("'unsafe-inline'")
      expect(last_response.headers['Content-Security-Policy']).not_to include('upgrade-insecure-requests')
      expect(last_response.headers['Strict-Transport-Security']).to be_nil
    end

    it 'serves HSTS and CSP upgrade-insecure-requests over HTTPS' do
      get '/', {}, { 'HTTP_X_FORWARDED_PROTO' => 'https' }

      expect(last_response).to be_ok
      expect(last_response.headers['Strict-Transport-Security']).to include('max-age=31536000')
      expect(last_response.headers['Content-Security-Policy']).to include('upgrade-insecure-requests')
    end

    it 'serves the SPA shell in development when built assets are absent', :aggregate_failures do
      allow(File).to receive(:exist?).and_call_original
      allow(File).to receive(:exist?).with(Html2rss::Web::App::FRONTEND_DIST_INDEX_PATH).and_return(false)

      ClimateControl.modify('RACK_ENV' => 'development') do
        get '/'
      end

      expect(last_response).to be_ok
      expect(last_response.body).to include('<div id="app"></div>')
      expect(last_response.body).to include('<script type="module" src="/src/main.tsx"></script>')
    end

    it 'does not render SPA app routes as backend paths' do
      ClimateControl.modify('RACK_ENV' => 'development') do
        get '/create'
      end

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
    end

    it 'does not serve the removed legacy frontend entrypoint' do
      get '/frontend/index.html'

      expect(last_response.status).to eq(404)
    end

    it 'serves static feed routes with caching headers' do
      stub_static_feed(rss_body: '<rss/>')
      get "/legacy-#{SecureRandom.hex(4)}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
      cache_control = last_response.headers['Cache-Control']
      expect(cache_control).to include('public')
      expect(cache_control).to include('max-age=10800')
      expect(last_response.body).to eq('<rss/>')
    end

    it 'answers 400 for a static feed route with an unparseable query string' do
      stub_static_feed
      get '/legacy', {}, { 'QUERY_STRING' => 'q=%zz' }

      expect(last_response.status).to eq(400)
    end

    it 'serves static json feed routes when json is requested by extension' do
      stub_static_feed
      get '/legacy.json'

      expect(json_feed_response_tuple).to eq(
        [200, 'application/feed+json', { 'version' => 'https://jsonfeed.org/version/1.1' }]
      )
    end

    it 'serves nested static feed routes' do
      allow(Html2rss::Web::LocalConfig).to receive(:find).with('team/releases').and_return({ channel: { ttl: 180 } })
      stub_static_renderers(static_feed_result(ttl: 180), rss_body: '<rss/>', json_body: static_feed_json)

      get '/team/releases.xml'

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
      expect(last_response.body).to eq('<rss/>')
    end

    it 'serves HEAD requests for static feed routes with negotiated headers only' do
      feed_name = "legacy-head-#{SecureRandom.hex(4)}"
      allow(Html2rss::Web::LocalConfig).to receive(:find).with(feed_name).and_return({ channel: { ttl: 180 } })
      stub_static_renderers(static_feed_result(ttl: 180), rss_body: '<rss/>', json_body: static_feed_json)

      head "/#{feed_name}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
      expect(last_response.headers['Cache-Control']).to include('max-age=10800')
      expect(last_response.body).to eq('')
    end

    it 'returns method not allowed for unsupported verbs on token feed routes' do
      post '/api/v1/feeds/test-token'

      expect(last_response.status).to eq(405)
    end

    it 'coerces string ttl values before cache expiry math' do
      feed_name = "legacy-ttl-#{SecureRandom.hex(4)}"
      allow(Html2rss::Web::LocalConfig).to receive(:find).with(feed_name).and_return({ channel: { ttl: '180' } })
      stub_static_renderers(static_feed_result(ttl: '180'), rss_body: '<rss/>', json_body: static_feed_json)

      get "/#{feed_name}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Cache-Control']).to include('max-age=10800')
    end

    it 'renders plain text not found when static feed config is missing' do
      get '/missing-feed'

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(last_response.body).to eq('Failed to generate feed: Not Found')
    end

    it 'renders plain text not found errors when static json feed config is missing' do
      get '/missing-feed.json'

      expect(json_feed_error_tuple).to eq(
        [404, 'text/plain; charset=utf-8', 'Failed to generate feed: Not Found']
      )
    end

    it 'renders service failures as non-cacheable plain text feed errors' do
      stub_static_service_error('legacy-service-error')

      expect(service_error_response_tuple('/legacy-service-error')).to eq(
        [500, 'text/plain; charset=utf-8', %w[max-age=0 must-revalidate no-cache no-store private],
         'Failed to generate feed: Internal Server Error']
      )
    end

    it 'hides unexpected internal error details from API responses' do
      allow(Html2rss::Web::Routes::ApiV1).to receive(:call).and_raise(StandardError, 'boom')

      get '/api/v1'

      expect(last_response.status).to eq(500)
      expect(last_response.headers['Content-Type']).to include('application/json')
      json = JSON.parse(last_response.body)
      expect(json.dig('error', 'code')).to eq(Html2rss::Web::InternalServerError::CODE)
      expect(json.dig('error', 'message')).to eq('Internal Server Error')
    end

    it 'keeps API auth failures on the JSON error contract in development mode' do
      ClimateControl.modify('RACK_ENV' => 'development') do
        post '/api/v1/feeds', JSON.generate(url: 'https://example.com/articles'),
             { 'CONTENT_TYPE' => 'application/json', 'HTTP_AUTHORIZATION' => 'Bearer invalid-token' }
      end

      expect(last_response.status).to eq(401)
      expect(last_response.headers['Content-Type']).to include('application/json')
      json = JSON.parse(last_response.body)
      expect(json.dig('error', 'code')).to eq(Html2rss::Web::UnauthorizedError::CODE)
      expect(json.dig('error', 'message')).to eq('Authentication required')
    end
  end

  describe 'error handling in development' do
    include Rack::Test::Methods

    def app = described_class

    before { allow(Html2rss::Web::RuntimeEnv).to receive(:development?).and_return(true) }

    it 'shows the exception page for an error nothing classifies', :aggregate_failures do
      allow(Html2rss::Web::Api::V1::Strategies).to receive(:index).and_raise(NoMethodError, 'bug')
      get '/api/v1/strategies'

      expect(last_response.status).to eq(500)
      expect(last_response.content_type).not_to include('application/json')
    end

    it 'keeps the JSON envelope for a deliberate internal server error', :aggregate_failures do
      allow(Html2rss::Web::Api::V1::Strategies).to receive(:index)
        .and_raise(Html2rss::Web::InternalServerError, 'Failed to create feed')
      get '/api/v1/strategies'

      expect(last_response.status).to eq(500)
      expect(last_response.content_type).to include('application/json')
    end

    it 'keeps the JSON envelope for a classified core error', :aggregate_failures do
      allow(Html2rss::Web::Api::V1::Strategies).to receive(:index)
        .and_raise(Html2rss::RequestService::RequestTimedOut, 'Request timed out')
      get '/api/v1/strategies'

      expect(last_response.status).to eq(504)
      expect(JSON.parse(last_response.body).dig('error', 'code')).to eq('GATEWAY_TIMEOUT')
    end
  end

  describe '.development?' do
    subject { described_class.development? }

    around do |example|
      ClimateControl.modify(RACK_ENV: env) { example.run }
    end

    context 'when RACK_ENV is development' do
      let(:env) { 'development' }

      it { is_expected.to be true }
    end

    context 'when RACK_ENV is not development' do
      let(:env) { 'test' }

      it { is_expected.to be false }
    end
  end

  describe 'index page' do
    include Rack::Test::Methods

    def app = described_class

    let(:dist) { described_class::FRONTEND_DIST_INDEX_PATH }
    let(:source) { described_class::FRONTEND_SOURCE_INDEX_PATH }

    def stub_file(path, exists:, content:)
      allow(File).to receive(:exist?).with(path).and_return(exists)
      allow(File).to receive(:read).with(path).and_return(content)
    end

    def stub_index(dist_exists:, source_exists:, development:)
      allow(File).to receive(:exist?).and_call_original
      allow(File).to receive(:read).and_call_original
      stub_file(dist, exists: dist_exists, content: '<dist/>')
      stub_file(source, exists: source_exists, content: '<source/>')
      allow(Html2rss::Web::RuntimeEnv).to receive(:development?).and_return(development)
    end

    it 'serves the built frontend when it exists, as HTML', :aggregate_failures do
      stub_index(dist_exists: true, source_exists: true, development: true)
      get '/'

      expect(last_response.body).to eq('<dist/>')
      expect(last_response.headers['Content-Type']).to eq('text/html')
    end

    it 'serves the built frontend outside development too' do
      stub_index(dist_exists: true, source_exists: false, development: false)
      get '/'

      expect(last_response.body).to eq('<dist/>')
    end

    it 'serves the source index in development when no build exists', :aggregate_failures do
      stub_index(dist_exists: false, source_exists: true, development: true)
      get '/'

      expect(last_response.body).to eq('<source/>')
      expect(last_response.headers['Content-Type']).to eq('text/html')
    end

    it 'falls back to the built-in page in development without any frontend files', :aggregate_failures do
      stub_index(dist_exists: false, source_exists: false, development: true)
      get '/'

      expect(last_response.body).to eq(described_class::FALLBACK_HTML)
      expect(last_response.headers['Content-Type']).to eq('text/html')
    end

    it 'never serves the source index outside development', :aggregate_failures do
      stub_index(dist_exists: false, source_exists: true, development: false)
      get '/'

      expect(last_response.body).to eq(described_class::FALLBACK_HTML)
      expect(File).not_to have_received(:read).with(source)
    end

    it 'falls back to the built-in page outside development without any frontend files' do
      stub_index(dist_exists: false, source_exists: false, development: false)
      get '/'

      expect(last_response.body).to eq(described_class::FALLBACK_HTML)
    end
  end
end
