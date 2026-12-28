# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe 'api/v1', openapi: { example_mode: :none }, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app
  def json_feed_error = JSON.parse(last_response.body).slice('version', 'title')

  def feed_result
    ok_render_result(feed: link_header_feed_double)
  end

  def feed_result_with_site_title(site_title)
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(feed: link_header_feed_double, site_title:,
                                                                  url: feed_url),
      ttl_seconds: 600,
      cache_key: 'feed_result:with-title'
    )
  end

  def execution_failure(error)
    Html2rss::Curation::Test::Result.new(
      success: false, item_count: 0, sample_items: [], channel_title: nil, channel_url: feed_url, strategy_used: nil,
      duration_seconds: 0.0, validation_issues: nil, error_message: error.message,
      failure_kind: Html2rss::Curation::Test::FailureKind[:execution], rss: nil, error:
    )
  end

  def service_error_result
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :error,
      ttl_seconds: 600,
      cache_key: 'feed_result:error',
      decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
      error_message: 'upstream timeout'
    )
  end

  def empty_result
    empty_feed_result(cache_key: 'feed_result:empty')
  end

  def extraction_empty_result
    empty_feed_result(
      cache_key: 'feed_result:extraction-empty',
      error_message: 'No feed items extracted after auto fallback',
      empty_reason: 'content_extraction_empty'
    )
  end

  # @param cache_key [String]
  # @param error_message [String, nil]
  # @param empty_reason [String]
  # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
  def empty_feed_result(cache_key:, error_message: nil, empty_reason: 'feed_empty')
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :empty,
      payload: empty_feed_payload,
      ttl_seconds: 600,
      cache_key:,
      decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
      error_message:,
      empty_reason:
    )
  end

  # @return [Html2rss::Web::Feeds::Contracts::RenderPayload]
  def empty_feed_payload
    Html2rss::Web::Feeds::Contracts::RenderPayload.new(
      feed: nil,
      site_title: feed_url,
      url: feed_url
    )
  end

  # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
  def ok_feed_result_with_payload
    ok_render_result(feed: link_header_feed_double, cache_key: 'feed_result:link-header')
  end

  def json_feed_service_error_tuple(token)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(service_error_result)
    get "/api/v1/feeds/#{token}.json"

    [
      last_response.status,
      last_response.content_type,
      last_response.headers['Cache-Control'],
      last_response.body
    ]
  end

  def ghost_feed_token
    token = Html2rss::Web::FeedToken::Signer.create(
      username: 'ghost',
      url: feed_url,
      secret_key: ENV.fetch('HTML2RSS_SECRET_KEY')
    )
    Html2rss::Web::FeedToken::Codec.encode(token)
  end

  def valid_feed_token
    Html2rss::Web::FeedToken.generate('admin', feed_url)
  end

  def post_feed_request(payload)
    header 'Authorization', "Bearer #{admin_token}"
    header 'Content-Type', 'application/json'
    post '/api/v1/feeds', payload.to_json
  end

  def json_feed_response_for(token)
    stub_json_feed_success
    get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }

    json_feed_headers_tuple
  end

  def stub_json_feed_success
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
    stub_feed_renderer
  end

  def json_feed_headers_tuple
    [
      last_response.status,
      last_response.content_type,
      last_response.headers['Cache-Control'],
      last_response.headers['Vary']
    ]
  end

  def expected_featured_feeds
    []
  end

  # @param token [String]
  # @return [String]
  def relative_feed_link_header(token)
    [
      "</api/v1/feeds/#{token}.xml>; rel=\"alternate\"; type=\"application/rss+xml\"",
      "</api/v1/feeds/#{token}.json>; rel=\"alternate\"; type=\"application/feed+json\""
    ].join(', ')
  end

  around do |example|
    ClimateControl.modify(AUTO_SOURCE_ENABLED: 'true') { example.run }
  end

  after do
    header 'Accept', nil
  end

  let(:admin_token) { 'CHANGE_ME_ADMIN_TOKEN' }
  let(:feed_url) { 'https://example.com/articles' }

  describe 'GET /api/v1', openapi: {
    summary: 'API metadata',
    operation_id: 'getApiMetadata',
    tags: ['Root'],
    security: [{}, { 'BearerAuth' => [] }]
  } do
    it 'returns API information', :aggregate_failures do
      get '/api/v1'

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')

      json = expect_success_response(last_response)
      expect(json.dig('data', 'api', 'name')).to eq('html2rss-web API')
    end

    it 'returns OpenAPI document URL in metadata', :aggregate_failures do
      get '/api/v1'

      expect(last_response.status).to eq(200)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'api', 'openapi_url')).to eq('http://example.org/openapi.yaml')
    end

    it 'returns instance feed-creation capability', :aggregate_failures do
      get '/api/v1'

      expect(last_response.status).to eq(200)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'instance', 'feed_creation')).to eq(
        'enabled' => true,
        'access_token_required' => true
      )
    end

    it 'publishes the demo token of a development quickstart' do
      ClimateControl.modify(RACK_ENV: 'development') { get '/api/v1' }

      expect(JSON.parse(last_response.body).dig('data', 'instance', 'feed_creation', 'demo_token')).to eq(admin_token)
    end

    it 'hides the customize capability from guests' do
      get '/api/v1'

      expect(JSON.parse(last_response.body).dig('data', 'instance')).not_to have_key('customize')
    end

    it 'returns the customize capability to a token holder' do
      header 'Authorization', "Bearer #{admin_token}"
      get '/api/v1'

      expect(JSON.parse(last_response.body).dig('data', 'instance', 'customize')).to eq('enabled' => true)
    end

    it 'hides the customize capability from an invalid token', openapi: false do
      header 'Authorization', 'Bearer not-a-token'
      get '/api/v1'

      expect(JSON.parse(last_response.body).dig('data', 'instance')).not_to have_key('customize')
    end

    it 'returns catalog pointer metadata', :aggregate_failures do
      get '/api/v1'

      expect(last_response.status).to eq(200)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'instance', 'catalog')).to eq(
        'enabled' => true,
        'url' => 'http://example.org/api/v1/configs'
      )
    end

    it 'returns API information with trailing slash', :aggregate_failures do
      get '/api/v1/'

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')

      json = expect_success_response(last_response)
      expect(json.dig('data', 'api', 'name')).to eq('html2rss-web API')
    end
  end

  describe 'GET /api/v1/configs', openapi: {
    summary: 'Config catalog',
    operation_id: 'getConfigCatalog',
    tags: ['Catalog'],
    security: [{}]
  } do
    # Seed warm last_result rows so OpenAPI infers string|null for code/at
    # (cold-only responses freeze both fields to null).
    before do
      Html2rss::Web::Feeds::LastResults.clear!
      Html2rss::Web::Feeds::LastResults.record(
        'fao.org/newsroom',
        Html2rss::Web::Feeds::Contracts::RenderResult.new(
          status: :ok,
          payload: nil,
          ttl_seconds: 600,
          cache_key: 'feed_result:catalog-openapi'
        ),
        clock: -> { Time.utc(2026, 8, 29, 8) }
      )
      Html2rss::Web::Feeds::LastResults.record(
        'ftc.gov/press-releases',
        Html2rss::Web::Feeds::Contracts::RenderResult.new(
          status: :empty,
          decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
          payload: nil,
          ttl_seconds: 600,
          cache_key: 'feed_result:catalog-openapi-empty'
        ),
        clock: -> { Time.utc(2026, 8, 29, 9) }
      )
    end

    after { Html2rss::Web::Feeds::LastResults.clear! }

    it 'returns the merged catalog with CORS headers', :aggregate_failures do
      get '/api/v1/configs'

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq('*')
      json = expect_success_response(last_response)
      expect(json.dig('meta', 'catalog_version')).to eq(2)
      expect(json.dig('meta', 'starters')).to be_an(Array)
      expect(json.dig('meta', 'starters').size).to be <= 3
      expect(json.dig('data', 'configs')).to be_an(Array)
      expect(json.dig('data', 'configs').first).to include(
        'id', 'path', 'source', 'directory', 'channel', 'parameters', 'last_result'
      )
      expect(json.dig('data', 'configs').first.fetch('last_result')).to include('state', 'code', 'at')
    end

    it 'exposes warm last_result and demotes empty from starters', :aggregate_failures, openapi: false do
      get '/api/v1/configs'

      json = expect_success_response(last_response)
      expect(json.dig('meta', 'starters')).not_to include('ftc.gov/press-releases')
      by_id = json.dig('data', 'configs').to_h { |row| [row.fetch('id'), row] }
      expect(by_id.fetch('fao.org/newsroom').fetch('last_result')).to include(
        'state' => 'ok', 'code' => nil, 'at' => '2026-08-29T08:00:00Z'
      )
      expect(by_id.fetch('ftc.gov/press-releases').fetch('last_result')).to include(
        'state' => 'empty', 'code' => 'EXTRACTION_EMPTY', 'at' => '2026-08-29T09:00:00Z'
      )
    end

    it 'types catalog parameters as free-form maps in the OpenAPI contract', openapi: false do
      skip 'public/openapi.yaml is being regenerated' if ENV['OPENAPI']

      parameters = YAML.safe_load_file('public/openapi.yaml').dig(
        'paths', '/configs', 'get', 'responses', '200', 'content', 'application/json', 'schema',
        'properties', 'data', 'properties', 'configs', 'items', 'properties', 'parameters', 'properties'
      )

      expect(parameters.transform_values { |schema| schema.except('description') }).to eq(
        'defaults' => { 'type' => 'object', 'additionalProperties' => true },
        'schema' => { 'type' => 'object', 'additionalProperties' => true }
      )
    end

    it 'returns 404 when the catalog is disabled', :aggregate_failures do
      ClimateControl.modify(CONFIG_CATALOG_ENABLED: 'false') do
        get '/api/v1/configs'

        expect(last_response.status).to eq(404)
        expect(JSON.parse(last_response.body)).to eq('error' => 'catalog_disabled')
      end
    end
  end

  describe 'OPTIONS /api/v1/configs', openapi: {
    summary: 'Config catalog preflight',
    operation_id: 'optionsConfigCatalog',
    tags: ['Catalog'],
    security: [{}]
  } do
    it 'responds to preflight requests with CORS headers', :aggregate_failures do
      options '/api/v1/configs'

      expect(last_response.status).to eq(204)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq('*')
      expect(last_response.headers['Access-Control-Allow-Methods']).to include('GET')
    end
  end

  describe 'GET /api/v1/openapi.yaml', openapi: false do
    it 'redirects the versioned OpenAPI path to the public spec', :aggregate_failures do
      get '/api/v1/openapi.yaml'

      expect(last_response.status).to eq(301)
      expect(last_response.headers['Location']).to eq('/openapi.yaml')
    end
  end

  describe 'GET /api/v1/unknown', openapi: false do
    it 'returns a JSON 404 instead of falling through to feed routes', :aggregate_failures do
      get '/api/v1/unknown'

      expect(last_response.status).to eq(404)
      expect(last_response.content_type).to include('application/json')
      expect(JSON.parse(last_response.body)).to include(
        'success' => false,
        'error' => include(
          'message' => Html2rss::Web::NotFoundError::DEFAULT_MESSAGE,
          'code' => Html2rss::Web::NotFoundError::CODE
        )
      )
    end
  end

  describe 'GET /api/v1/health', openapi: {
    summary: 'Authenticated health check',
    operation_id: 'getHealthStatus',
    tags: ['Health'],
    security: [{ 'BearerAuth' => [] }]
  } do
    after do
      header 'Authorization', nil
    end

    let(:perform_request) { -> { get '/api/v1/health' } }

    it_behaves_like 'api error contract', {
      status: 401,
      code: Html2rss::Web::UnauthorizedError::CODE,
      kind: 'auth',
      retryable: false,
      next_action: 'enter_token',
      retry_action: 'none'
    }

    it 'returns health status when token is valid', :aggregate_failures do
      ClimateControl.modify(HEALTH_CHECK_TOKEN: 'health-token') do
        header 'Authorization', 'Bearer health-token'
        get '/api/v1/health'

        expect(last_response.status).to eq(200)
        json = expect_success_response(last_response)
        expect(json.dig('data', 'health', 'status')).to eq('healthy')
      end
    end

    it 'rejects a blank health token', :aggregate_failures, openapi: false do
      ClimateControl.modify(HEALTH_CHECK_TOKEN: '   ') do
        header 'Authorization', 'Bearer health-token'
        get '/api/v1/health'

        expect(last_response.status).to eq(401)
      end
    end

    it 'rejects the placeholder health token', :aggregate_failures, openapi: false do
      ClimateControl.modify(HEALTH_CHECK_TOKEN: 'CHANGE_ME_HEALTH_CHECK_TOKEN') do
        header 'Authorization', 'Bearer CHANGE_ME_HEALTH_CHECK_TOKEN'
        get '/api/v1/health'

        expect(last_response.status).to eq(401)
      end
    end

    it 'returns health status when the configured environment token is valid', :aggregate_failures, openapi: false do
      ClimateControl.modify(HEALTH_CHECK_TOKEN: 'rotated-health-token') do
        allow(Html2rss::Web::Auth).to receive(:authenticate).and_call_original

        header 'Authorization', 'Bearer rotated-health-token'
        get '/api/v1/health'

        expect(last_response.status).to eq(200)
        json = expect_success_response(last_response)
        expect(json.dig('data', 'health', 'status')).to eq('healthy')
      end
    end

    it 'returns health status after production-style env scrubbing', :aggregate_failures, openapi: false do
      capture_scrubbed_runtime_env(
        'RACK_ENV' => 'production',
        'HEALTH_CHECK_TOKEN' => 'scrubbed-health-token'
      ) do
        header 'Authorization', 'Bearer scrubbed-health-token'
        get '/api/v1/health'

        expect(ENV.fetch('HEALTH_CHECK_TOKEN', nil)).to be_nil
        expect(last_response.status).to eq(200)
        json = expect_success_response(last_response)
        expect(json.dig('data', 'health', 'status')).to eq('healthy')
      end
    end

    it 'returns error when configuration fails', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return({ username: 'health-check' })
      allow(Html2rss::Web::LocalConfig).to receive(:load_snapshot).and_raise(StandardError, 'boom')

      ClimateControl.modify(HEALTH_CHECK_TOKEN: 'health-token') do
        header 'Authorization', 'Bearer health-token'
        get '/api/v1/health'
      end

      expect(last_response.status).to eq(500)
      json = expect_error_response(last_response,
                                   code: Html2rss::Web::InternalServerError::CODE,
                                   kind: 'server',
                                   retryable: false,
                                   next_action: 'none',
                                   retry_action: 'none')
      expect(json.dig('error', 'message')).to eq(Html2rss::Web::HealthCheckFailedError::DEFAULT_MESSAGE)
    end
  end

  describe 'GET /api/v1/health/ready', openapi: {
    summary: 'Readiness probe',
    operation_id: 'getReadinessProbe',
    tags: ['Health'],
    security: [{}]
  } do
    it 'does not report ready when configuration cannot load', :aggregate_failures, openapi: false do
      allow(Html2rss::Web::LocalConfig).to receive(:load_snapshot).and_raise(StandardError, 'boom')

      get '/api/v1/health/ready'

      expect(last_response.status).not_to eq(200)
    end

    it 'returns readiness status without authentication', :aggregate_failures do
      get '/api/v1/health/ready'

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')
      json = expect_success_response(last_response)
      expect(json.dig('data', 'health', 'status')).to eq('healthy')
    end
  end

  describe 'GET /api/v1/health/live', openapi: {
    summary: 'Liveness probe',
    operation_id: 'getLivenessProbe',
    tags: ['Health'],
    security: [{}]
  } do
    it 'stays alive when configuration cannot load', :aggregate_failures, openapi: false do
      allow(Html2rss::Web::LocalConfig).to receive(:load_snapshot).and_raise(StandardError, 'boom')

      get '/api/v1/health/live'

      expect(last_response.status).to eq(200)
    end

    it 'returns liveness status without authentication', :aggregate_failures do
      get '/api/v1/health/live'

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')
      json = expect_success_response(last_response)
      expect(json.dig('data', 'health', 'status')).to eq('alive')
    end
  end

  describe 'GET /api/v1/strategies', openapi: {
    summary: 'List extraction strategies',
    operation_id: 'listStrategies',
    tags: ['Strategies'],
    security: [{}]
  } do
    it 'returns available strategies', :aggregate_failures do
      get '/api/v1/strategies'

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')
      json = expect_success_response(last_response)
      strategies = json.dig('data', 'strategies')
      expect(strategies.map { |s| s['id'] }).to eq(%w[default botasaurus])
      expect(strategies.map { |s| s['display_name'] }).to eq(['Default', 'Browser (Botasaurus)'])
    end
  end

  describe 'GET /api/v1/feeds/:token', openapi: {
    summary: 'Render feed by token',
    operation_id: 'renderFeedByToken',
    tags: ['Feeds'],
    security: [{}],
    example_mode: :multiple
  } do
    before do
      stub_const('Html2rss::FeedChannel', Class.new { attr_reader :ttl })
      stub_const('Html2rss::Feed', Class.new { attr_reader :channel })
    end

    it 'returns unauthorized when account not found', :aggregate_failures, openapi: false do
      get "/api/v1/feeds/#{ghost_feed_token}", {}, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(401)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.body).to include('Account not found')
    end

    it 'renders feed for a valid token', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', feed_url, strategy: 'default')

      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
      stub_feed_renderer

      get "/api/v1/feeds/#{token}.xml"

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/xml')
    end

    it 'returns 304 without a body when If-None-Match matches the feed ETag', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', feed_url, strategy: 'default')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
      stub_feed_renderer
      get "/api/v1/feeds/#{token}.xml"
      etag = last_response.headers['ETag']

      get "/api/v1/feeds/#{token}.xml", {}, { 'HTTP_IF_NONE_MATCH' => etag }

      expect(last_response.status).to eq(304)
      expect(last_response.body).to be_empty
      expect(last_response.headers['ETag']).to eq(etag)
    end

    it 'returns alternate Link headers for successful feeds', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/link-headers", strategy: 'default')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(ok_feed_result_with_payload)

      get "/api/v1/feeds/#{token}.xml", {}, { 'HTTP_HOST' => 'example.test' }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Vary']).to include('Accept', 'Host')
      expect(last_response.headers['Link']).to eq(relative_feed_link_header(token))
    end

    it 'uses relative Link targets and varies JSON feed_url by Host', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/host-vary", strategy: 'default')
      feed = link_header_feed_double
      allow(Html2rss::Web::Feeds::Service).to receive(:call)
        .and_return(ok_render_result(feed: feed, cache_key: 'feed_result:host-vary'))

      get "/api/v1/feeds/#{token}.json", {}, { 'HTTP_HOST' => 'feeds.example.test' }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Vary']).to include('Accept', 'Host')
      expect(last_response.headers['Link']).to eq(relative_feed_link_header(token))
      expect(last_response.headers['Link']).not_to include('feeds.example.test')
      expect(feed).to have_received(:to_json_feed)
        .with(feed_url: "http://feeds.example.test/api/v1/feeds/#{token}.json")
    end

    it 'renders json feed for a valid token when requested through Accept', :aggregate_failures do
      status, content_type, cache_control, vary = json_feed_response_for(valid_feed_token)

      expect([status, content_type]).to eq([200, 'application/feed+json'])
      expect(cache_control).to include('max-age=600')
      expect(vary).to include('Accept', 'Host')
    end

    describe 'customized tokens while customize is disabled' do
      def render_status(token)
        ClimateControl.modify(CUSTOMIZE_ENABLED: 'false') { json_feed_response_for(token).first }
      end

      it 'forbids tokens carrying signed selectors or options before any fetch', :aggregate_failures, openapi: false do
        selectors_token = Html2rss::Web::FeedToken.generate('admin', feed_url, selectors: { items: { selector: 'a' } })
        options_token = Html2rss::Web::FeedToken.generate('admin', feed_url, options: { channel: { language: 'de' } })

        expect([render_status(selectors_token), render_status(options_token)]).to eq([403, 403])
        expect(Html2rss::Web::Feeds::Service).not_to have_received(:call)
      end

      it 'still renders plain tokens', openapi: false do
        expect(render_status(valid_feed_token)).to eq(200)
      end

      %w[false true].each do |enabled|
        it "renders a token signed with t=faraday while CUSTOMIZE_ENABLED=#{enabled}", :aggregate_failures,
           openapi: false do
          token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/faraday-#{enabled}", strategy: 'faraday')
          stub_json_feed_success
          ClimateControl.modify(CUSTOMIZE_ENABLED: enabled) do
            get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }
          end

          expect(last_response.status).to eq(200)
          expect(Html2rss::Web::Feeds::Service).to have_received(:call)
            .with(having_attributes(generator_input: hash_including(strategy: :faraday)))
        end
      end
    end

    describe 'tokens signed with the previous customize version' do
      def legacy_token(**claims)
        token = Html2rss::Web::FeedToken.generate('admin', feed_url, strategy: 'default', **claims)
        legacy = Html2rss::Web::FeedToken.validate(token).with(customize_version: 1)
        allow(Html2rss::Web::FeedToken).to receive(:validate).and_call_original
        allow(Html2rss::Web::FeedToken).to receive(:validate).with(token).and_return(legacy)
        token
      end

      # The feed endpoint's one 422 entry is the empty-extraction example; its description names this case too.
      it 'asks to recreate a feed whose version-1 token carries selectors, before any fetch', :aggregate_failures,
         openapi: false do
        token = legacy_token(selectors: { items: { selector: 'a' } })
        allow(Html2rss::Web::Feeds::Service).to receive(:call)

        get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }

        expect(last_response.status).to eq(422)
        expect(last_response.body).to include('Recreate this feed')
        expect(Html2rss::Web::Feeds::Service).not_to have_received(:call)
      end

      it 'still renders a version-1 token that carries options but no selectors', openapi: false do
        expect(json_feed_response_for(legacy_token(options: { channel: { language: 'de' } })).first).to eq(200)
      end

      it 'renders a version-2 token with selectors', openapi: false do
        token = Html2rss::Web::FeedToken.generate('admin', feed_url, selectors: { items: { selector: 'a' } })

        expect(json_feed_response_for(token).first).to eq(200)
      end
    end

    it 'prefers xml when Accept quality outranks json', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', feed_url, strategy: 'default')

      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
      stub_feed_renderer

      get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/xml;q=1.0, application/feed+json;q=0.2' }

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/xml')
    end

    it 'ignores query param strategy overrides', :aggregate_failures, openapi: false do
      token = Html2rss::Web::FeedToken.generate('admin', feed_url, strategy: 'default')

      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
      stub_feed_renderer

      get "/api/v1/feeds/#{token}", { strategy: 'bad' }, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/xml')
    end

    it 'returns unauthorized for invalid tokens', :aggregate_failures do
      get '/api/v1/feeds/invalid-token', {}, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(401)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.body).to include('Invalid token')
    end

    it 'returns bad request when the query string cannot be parsed', :aggregate_failures, openapi: false do
      get "/api/v1/feeds/#{valid_feed_token}", {}, { 'HTTP_ACCEPT' => 'application/xml', 'QUERY_STRING' => 'q=%zz' }

      expect(last_response.status).to eq(400)
    end

    it 'returns bad request when the request cannot be parsed', :aggregate_failures do
      allow_any_instance_of(Rack::Request).to receive(:GET).and_raise(Rack::QueryParser::InvalidParameterError) # rubocop:disable RSpec/AnyInstance

      get "/api/v1/feeds/#{valid_feed_token}", {}, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(400)
    end

    it 'does not expose a feed status endpoint', :aggregate_failures, openapi: false do
      get "/api/v1/feeds/#{valid_feed_token}/status"

      expect(last_response.status).to eq(404)
      expect(last_response.content_type).to include('application/json')
      expect(response_json(last_response).dig('error', 'code')).to eq(Html2rss::Web::NotFoundError::CODE)
    end

    it 'returns plain text errors when requested by json extension' do
      get '/api/v1/feeds/invalid-token.json'

      expect([last_response.status, last_response.headers['Content-Type'], last_response.body]).to eq(
        [401, 'text/plain; charset=utf-8', 'Failed to generate feed: Invalid token']
      )
    end

    it 'returns forbidden when auto source is disabled', :aggregate_failures do
      unique_url = "#{feed_url}/disabled"
      token = Html2rss::Web::FeedToken.generate('admin', unique_url, strategy: 'default')

      ClimateControl.modify(AUTO_SOURCE_ENABLED: 'false') do
        get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/xml' }
      end

      expect(last_response.status).to eq(403)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.body).to include(Html2rss::Web::AutoSourceDisabledError::DEFAULT_MESSAGE)
    end

    it 'returns plain text forbidden errors when requested through Accept', :aggregate_failures do
      unique_url = "#{feed_url}/disabled-json"
      token = Html2rss::Web::FeedToken.generate('admin', unique_url, strategy: 'default')

      ClimateControl.modify(AUTO_SOURCE_ENABLED: 'false') do
        get "/api/v1/feeds/#{token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }
      end

      expect([last_response.status, last_response.headers['Content-Type'], last_response.body]).to eq(
        [403, 'text/plain; charset=utf-8', "Failed to generate feed: #{Html2rss::Web::AutoSourceDisabledError::DEFAULT_MESSAGE}"]
      )
    end

    it 'returns non-cacheable feed errors when service generation fails', :aggregate_failures do
      unique_url = "#{feed_url}/service-error-xml"
      token = Html2rss::Web::FeedToken.generate('admin', unique_url, strategy: 'default')

      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(service_error_result)

      get "/api/v1/feeds/#{token}.xml"

      expect(last_response.status).to eq(500)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.headers['Cache-Control']).to include('no-store')
      expect(last_response.body).to include('Internal Server Error')
    end

    it 'returns non-cacheable plain text errors when service generation fails for json', :aggregate_failures,
       openapi: false do
      unique_url = "#{feed_url}/service-error-json"
      token = Html2rss::Web::FeedToken.generate('admin', unique_url, strategy: 'default')

      status, content_type, cache_control, body = json_feed_service_error_tuple(token)

      expect([status, content_type, body]).to eq(
        [500, 'text/plain; charset=utf-8', 'Failed to generate feed: Internal Server Error']
      )
      expect(cache_control).to include('no-store')
    end

    it 'returns 422 for empty extraction feeds in xml representation', :aggregate_failures,
       openapi: { description: 'returns 422 for empty extraction, or FEED_RECREATE_REQUIRED when the token predates ' \
                               'the current parser and must be recreated' } do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/empty-xml", strategy: 'default')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(extraction_empty_result)

      get "/api/v1/feeds/#{token}.xml"

      expect(last_response.status).to eq(422)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.headers['Cache-Control']).to include('max-age=600')
      expect(last_response.body).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    end

    it 'returns 422 for empty extraction feeds in json feed representation', :aggregate_failures,
       openapi: { description: 'returns 422 for empty extraction, or FEED_RECREATE_REQUIRED when the token predates ' \
                               'the current parser and must be recreated' } do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/empty-json", strategy: 'default')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(extraction_empty_result)

      get "/api/v1/feeds/#{token}.json"

      expect(last_response.status).to eq(422)
      expect(last_response.content_type).to eq('text/plain; charset=utf-8')
      expect(last_response.headers['Cache-Control']).to include('max-age=600')
      expect(last_response.body).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    end

    # rubocop:disable-next RSpec/ExampleLength
    it 'returns 429 when rate limit is exceeded', :aggregate_failures do
      allow(Html2rss::Web::Flags).to receive_messages(
        rate_limit_enabled?: true,
        rate_limit_max_requests: 1,
        rate_limit_window_seconds: 60
      )

      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/rate-limited-429", strategy: 'default')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
      stub_feed_renderer

      get "/api/v1/feeds/#{token}.xml", {}, { 'REMOTE_ADDR' => '192.168.99.1' }
      expect(last_response.status).to eq(200)

      get "/api/v1/feeds/#{token}.xml", {}, { 'REMOTE_ADDR' => '192.168.99.1' }
      expect(last_response.status).to eq(429)
      expect(last_response.headers['Retry-After']).not_to be_nil
    end

    it 'returns 503 when the scraper queue times out', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/timeout-503", strategy: 'default')

      error = Html2rss::RequestService::RequestTimedOut.new('queue timed out', timeout_phase: 'queue')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_raise(error)

      get "/api/v1/feeds/#{token}.xml"

      expect(last_response.status).to eq(503)
      expect(last_response.headers['Retry-After']).not_to be_nil
    end

    it 'returns 504 when the gateway times out', :aggregate_failures do
      token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/timeout-504", strategy: 'default')

      allow(Html2rss::Web::Feeds::Service).to receive(:call)
        .and_raise(Html2rss::RequestService::RequestTimedOut.new('gateway timeout'))

      get "/api/v1/feeds/#{token}.xml"

      expect(last_response.status).to eq(504)
      expect(last_response.headers['Retry-After']).not_to be_nil
    end

    {
      Html2rss::RequestService::MalformedResponse => 502,
      Html2rss::RequestService::UnsupportedResponseContentType => 502,
      Html2rss::RequestService::ResponseTooLarge => 422
    }.each do |error_class, status|
      # The 422 entry already documents an empty extraction; this one only pins the status.
      it "answers #{status} when core raises #{error_class.name.split('::').last}",
         openapi: status == 422 ? false : {} do
        name = error_class.name.split('::').last
        token = Html2rss::Web::FeedToken.generate('admin', "#{feed_url}/#{name}", strategy: 'default')
        allow(Html2rss).to receive(:feed_result).and_raise(error_class.new('upstream response rejected'))

        get "/api/v1/feeds/#{token}.xml"

        expect(last_response.status).to eq(status)
      end
    end
  end

  describe 'POST /api/v1/feeds', openapi: {
    summary: 'Create a feed',
    operation_id: 'createFeed',
    tags: ['Feeds'],
    security: [{ 'BearerAuth' => [] }]
  } do
    let(:request_params) do
      {
        url: feed_url
      }
    end

    let(:perform_request) do
      lambda do
        header 'Content-Type', 'application/json'
        post '/api/v1/feeds', request_params.to_json
      end
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
    end

    after do
      header 'Authorization', nil
    end

    it_behaves_like 'api error contract', {
      status: 401,
      code: Html2rss::Web::UnauthorizedError::CODE,
      kind: 'auth',
      retryable: false,
      next_action: 'enter_token',
      retry_action: 'none'
    }

    it 'creates a feed when request is valid', :aggregate_failures do
      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/json'
      post '/api/v1/feeds', request_params.to_json

      expect(last_response.status).to eq(201)
      json = expect_success_response(last_response)
      expect_feed_payload(json)
      expect(json.fetch('data')).not_to have_key('conversion')
      expect(last_response.headers['Content-Type']).to include('application/json')
    end

    describe 'the preview of what create extracted' do # rubocop:disable RSpec/MultipleMemoizedHelpers
      let(:items) do
        [{ title: 'First post', url: 'https://example.com/1', date_published: '2024-01-05T10:00:00+00:00',
           content_text: 'Teaser' }]
      end
      let(:scrape) do
        instance_double(Html2rss::FeedResult, empty?: false, channel_title: 'Example', status: nil,
                                              to_json_feed: { version: 'v', title: 'Example', items: })
      end
      let(:quality_metrics) do
        { item_count: 1, unique_url_count: 1, junk_title_count: 0, short_title_count: 0, low_word_count: 1 }
      end
      let(:rating_reasons) { [] }
      let(:quality) do
        Html2rss::Curation::Test::QualityReport.new(warnings: [:low_word_count], metrics: quality_metrics,
                                                    native_feed: nil, defer_reason: nil, rating_reasons:)
      end
      let(:run) do
        Html2rss::Curation::Test::Result.new(
          success: true, item_count: 1, sample_items: [], channel_title: 'Example', channel_url: feed_url,
          strategy_used: :faraday, duration_seconds: 0.1, validation_issues: nil, error_message: nil,
          failure_kind: nil, rss: '<rss/>', quality_report: quality, feed_result: scrape
        )
      end

      before do
        Html2rss::Web::Feeds::Cache.clear!
        allow(Html2rss::Web::Feeds::Service).to receive(:call).and_call_original
        allow(Html2rss).to receive_messages(test: run, feed_result: scrape)
        stub_feed_renderer
      end

      it 'carries the items and quality of the one extraction, which the feed then serves', :aggregate_failures,
         openapi: false do
        post_feed_request(url: feed_url)
        token = JSON.parse(last_response.body).dig('data', 'feed', 'feed_token')
        get "/api/v1/feeds/#{token}.json"

        expect(last_response.status).to eq(200)
        expect(Html2rss).to have_received(:test).once
        expect(Html2rss).not_to have_received(:feed_result)
      end

      it 'answers with the data of POST /feeds/preview plus the excerpts', :aggregate_failures, openapi: false do
        post_feed_request(url: feed_url)

        expect(last_response.status).to eq(201)
        expect(JSON.parse(last_response.body).dig('data', 'preview')).to include(
          'item_count' => 1,
          'sample_items' => [{ 'title' => 'First post', 'url' => 'https://example.com/1',
                               'published_at' => '2024-01-05T10:00:00+00:00', 'excerpt' => 'Teaser' }],
          'quality_report' => include('warnings' => ['low_word_count']), 'failure_kind' => nil, 'dom_outline' => [],
          'looks_poor' => false
        )
      end

      it 'sends the items and core\'s poor rating alone while Customize is off', :aggregate_failures,
         openapi: false do
        ClimateControl.modify(CUSTOMIZE_ENABLED: 'false') { post_feed_request(url: feed_url) }

        expect(JSON.parse(last_response.body).dig('data', 'preview').keys).to contain_exactly(
          'item_count', 'sample_items', 'looks_poor'
        )
        expect(Html2rss).to have_received(:test).once
        expect(Html2rss).not_to have_received(:feed_result)
      end

      it 'sends looks_poor true when core rates the feed poor', openapi: false do
        rating_reasons << :sparse

        post_feed_request(url: feed_url)

        expect(JSON.parse(last_response.body).dig('data', 'preview', 'looks_poor')).to be(true)
      end

      it 'sends no looks_poor when the feed cache answered the create', :aggregate_failures, openapi: false do
        rating_reasons << :sparse
        post_feed_request(url: feed_url)
        post_feed_request(url: feed_url)

        expect(Html2rss).to have_received(:test).once
        expect(JSON.parse(last_response.body).dig('data', 'preview')).not_to have_key('looks_poor')
      end

      it 'sends no looks_poor for a selector config, which core does not rate', :aggregate_failures,
         openapi: false do
        unrated = run.with(quality_report: quality.with(rating_reasons: nil))
        allow(Html2rss).to receive(:test).and_return(unrated)

        ClimateControl.modify(CUSTOMIZE_ENABLED: 'true') do
          post_feed_request(url: feed_url, selectors: { items: { selector: 'article' } })
        end

        expect(last_response.status).to eq(201)
        expect(JSON.parse(last_response.body).dig('data', 'preview')).not_to have_key('looks_poor')
      end
    end

    it 'answers 400 BAD_REQUEST when the query string cannot be parsed', :aggregate_failures, openapi: false do
      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/json'
      post '/api/v1/feeds', request_params.to_json, { 'QUERY_STRING' => 'q=%zz' }

      expect(last_response.status).to eq(400)
      expect(JSON.parse(last_response.body).dig('error', 'code')).to eq('BAD_REQUEST')
    end

    it 'emits error_code, url, and diagnostics on create failure', openapi: false do # rubocop:disable RSpec/ExampleLength
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(extraction_empty_result)
      allow(Html2rss::Web::Observability).to receive(:emit).and_call_original

      post_feed_request(url: feed_url)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(
          event_name: 'feed.create',
          outcome: 'failure',
          details: hash_including(
            :error_message,
            error_code: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.code,
            url: feed_url
          )
        )
      )
    end

    {
      Html2rss::RequestService::UnresolvableHost => [422, 'UNRESOLVABLE_HOST'],
      Html2rss::RequestService::MalformedResponse => [502, 'UPSTREAM_ERROR'],
      Html2rss::RequestService::UnsupportedResponseContentType => [502, 'UPSTREAM_ERROR'],
      Html2rss::RequestService::ResponseTooLarge => [422, 'FETCH_LIMIT_EXCEEDED']
    }.each do |error_class, (status, code)|
      it "answers #{status} #{code} when core raises #{error_class.name.split('::').last}", :aggregate_failures do
        allow(Html2rss::Web::Feeds::Service).to receive(:call).and_call_original
        error = error_class.new('upstream response rejected')
        # Customize on runs core's test, which reports the error on its result instead of raising it.
        allow(Html2rss).to receive(:feed_result).and_raise(error)
        allow(Html2rss).to receive(:test).and_return(execution_failure(error))

        post_feed_request(url: "#{feed_url}/#{error_class.name.split('::').last}")

        expect(last_response.status).to eq(status)
        expect(JSON.parse(last_response.body).dig('error', 'code')).to eq(code)
      end
    end

    it 'adopts scraped site_title from Service execution when available', :aggregate_failures do
      allow(Html2rss::Web::Feeds::Service).to receive(:call)
        .and_return(feed_result_with_site_title('Live Scraped Site Title'))

      post_feed_request(url: feed_url)

      expect(last_response.status).to eq(201)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'feed', 'name')).to eq('Live Scraped Site Title')
    end

    describe 'with selectors' do
      let(:selectors) { { items: { selector: 'article' }, title: { selector: 'h2' } } }

      it 'signs validated selectors into the minted token', :aggregate_failures, openapi: false do
        ClimateControl.modify(CUSTOMIZE_ENABLED: 'true') { post_feed_request(url: feed_url, selectors:) }

        expect(last_response.status).to eq(201)
        token = JSON.parse(last_response.body).dig('data', 'feed', 'feed_token')
        expect(Html2rss::Web::FeedToken.validate(token).selectors).to eq(selectors)
      end

      it 'forbids selectors while customize is disabled', openapi: false do
        ClimateControl.modify(CUSTOMIZE_ENABLED: 'false') { post_feed_request(url: feed_url, selectors:) }

        expect(last_response.status).to eq(403)
      end

      it 'rejects schema-invalid selectors', openapi: false do
        ClimateControl.modify(CUSTOMIZE_ENABLED: 'true') do
          post_feed_request(url: feed_url, selectors: { items: { selector: '' } })
        end

        expect(last_response.status).to eq(400)
      end
    end

    describe 'with customize options' do
      let(:options) do
        { filters: { exclude: [{ field: 'title', contains: 'Anzeige' }] },
          auto_source: { cleanup: { keep_sponsored: true } },
          channel: { language: 'de', time_zone: 'Europe/Berlin' } }
      end

      def post_with_customize(enabled, **payload)
        ClimateControl.modify(CUSTOMIZE_ENABLED: enabled) { post_feed_request(url: feed_url, **payload) }
      end

      it 'signs validated options into the minted token', :aggregate_failures, openapi: false do
        post_with_customize('true', **options)

        expect(last_response.status).to eq(201)
        token = JSON.parse(last_response.body).dig('data', 'feed', 'feed_token')
        expect(Html2rss::Web::FeedToken.validate(token).options).to eq(options)
      end

      it 'signs a published strategy into the minted token with Customize', :aggregate_failures, openapi: false do
        post_with_customize('true', strategy: 'botasaurus')

        expect(last_response.status).to eq(201)
        token = JSON.parse(last_response.body).dig('data', 'feed', 'feed_token')
        expect(Html2rss::Web::FeedToken.validate(token).strategy).to eq('botasaurus')
      end

      it 'ignores the strategy while customize is disabled', :aggregate_failures, openapi: false do
        post_with_customize('false', strategy: 'default')

        expect(last_response.status).to eq(201)
        token = JSON.parse(last_response.body).dig('data', 'feed', 'feed_token')
        expect(Html2rss::Web::FeedToken.validate(token).strategy).to be_nil
      end

      it 'rejects a strategy GET /strategies does not publish', openapi: false do
        post_with_customize('true', strategy: 'faraday')

        expect(last_response.status).to eq(400)
      end

      it 'forbids options while customize is disabled', openapi: false do
        post_with_customize('false', channel: { language: 'de' })

        expect(last_response.status).to eq(403)
      end

      it 'rejects malformed options', :aggregate_failures, openapi: false do
        oversized = { filters: { exclude: [{ field: 'title', contains: 'x' * 1_100 }] } }
        [{ channel: { url: 'https://evil.test/' } }, { channel: { title: 'x' } }, { filters: { regex: 'x' } },
         oversized, { channel: { language: 'German' } }, { channel: { time_zone: 'Mars/Olympus' } },
         { auto_source: { cleanup: { keep_sponsored: 'yes' } } }].each do |payload|
          post_with_customize('true', **payload)

          expect(last_response.status).to eq(400), payload.inspect
        end
      end

      it 'names the option key core rejected', :aggregate_failures,
         openapi_description: 'rejects an invalid body; `issues` names each config key core rejected' do
        post_with_customize('true', channel: { language: 'xx_invalid' })

        expect(last_response.status).to eq(400)
        expect(JSON.parse(last_response.body).dig('error', 'issues'))
          .to eq([{ 'path' => %w[channel language], 'message' => 'is in invalid format' }])
      end

      it 'rejects auto_source options beside selectors', openapi: false do
        post_with_customize('true', selectors: { items: { selector: 'article' } },
                                    auto_source: { cleanup: { keep_sponsored: true } })

        expect(last_response.status).to eq(400)
      end
    end

    it 'prefers explicit requested name over scraped site_title', :aggregate_failures do
      allow(Html2rss::Web::Feeds::Service).to receive(:call)
        .and_return(feed_result_with_site_title('Live Scraped Site Title'))

      post_feed_request(url: feed_url, name: 'My Custom Feed Name')

      expect(last_response.status).to eq(201)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'feed', 'name')).to eq('My Custom Feed Name')
    end

    it 'normalizes hostname-only input to https before feed creation', :aggregate_failures do
      post_feed_request(url: 'example.com/articles')

      expect(last_response.status).to eq(201)
      json = expect_success_response(last_response)
      expect(json.dig('data', 'feed', 'url')).to eq('https://example.com/articles')
    end

    it 'returns forbidden for authenticated requests when auto source is disabled', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/json'

      ClimateControl.modify(AUTO_SOURCE_ENABLED: 'false') do
        post '/api/v1/feeds', request_params.to_json
      end

      expect(last_response.status).to eq(403)
      json = expect_error_response(
        last_response,
        code: Html2rss::Web::ForbiddenError::CODE,
        kind: 'input',
        retryable: false,
        next_action: 'correct_input',
        retry_action: 'none'
      )
      expect(json.dig('error', 'message')).to eq(Html2rss::Web::AutoSourceDisabledError::DEFAULT_MESSAGE)
    end

    it 'returns 429 when rate limit is exceeded', :aggregate_failures do
      allow(Html2rss::Web::Flags).to receive_messages(
        rate_limit_enabled?: true,
        rate_limit_max_requests: 1,
        rate_limit_window_seconds: 60
      )

      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/json'
      post '/api/v1/feeds', { url: 'https://example.com/articles-post-429' }.to_json, { 'REMOTE_ADDR' => '192.168.99.2' }
      expect(last_response.status).to eq(201)

      post '/api/v1/feeds', { url: 'https://example.com/articles-post-429' }.to_json, { 'REMOTE_ADDR' => '192.168.99.2' }
      expect(last_response.status).to eq(429)
      expect(last_response.headers['Retry-After']).not_to be_nil
    end

    it 'returns 400 when request body exceeds maximum allowed bytes', :aggregate_failures,
       openapi_description: 'rejects an invalid body; `issues` names each config key core rejected' do
      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/json'

      oversized_payload = { url: 'https://example.com/articles', padding: 'x' * 100_000 }.to_json
      # The API closes the input it stops reading; the OpenAPI recorder reads the request body afterwards.
      reopenable = Class.new(StringIO) { def close = nil }
      post '/api/v1/feeds', oversized_payload, { 'rack.input' => reopenable.new(oversized_payload) }

      expect(last_response.status).to eq(400)
      json = JSON.parse(last_response.body)
      expect(json.dig('error', 'message')).to eq('Payload too large')
    end

    it 'returns 400 when form-urlencoded request body exceeds maximum allowed bytes', :aggregate_failures,
       openapi: false do
      header 'Authorization', "Bearer #{admin_token}"
      header 'Content-Type', 'application/x-www-form-urlencoded'

      oversized_payload = "url=https://example.com/articles&#{'x' * 100_000}"
      post '/api/v1/feeds', oversized_payload

      expect(last_response.status).to eq(400)
      json = JSON.parse(last_response.body)
      expect(json.dig('error', 'message')).to eq('Payload too large')
    end
  end
end
