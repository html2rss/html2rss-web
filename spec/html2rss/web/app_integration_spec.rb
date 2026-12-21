# frozen_string_literal: true

require 'spec_helper'
require 'rack/test'
require 'cgi'
require 'climate_control'
require 'json'
require 'securerandom'

RSpec.describe Html2rss::Web::App, :aggregate_failures do # rubocop:disable RSpec/MultipleMemoizedHelpers
  include Rack::Test::Methods

  let(:app) { described_class.freeze.app }

  let(:feed_url) { 'https://example.com/articles' }
  let(:feed_token) do
    Html2rss::Web::FeedToken.generate(account[:username], feed_url, strategy: 'default')
  end
  let(:encoded_feed_token) { CGI.escape(feed_token) }

  let(:account) do
    {
      username: 'testuser',
      token: 'test-token-abc123',
      allowed_urls: ['https://example.com/*']
    }
  end

  let(:accounts_config) do
    {
      auth: {
        accounts: [account, { username: 'admin', token: 'admin-token-xyz789', allowed_urls: ['*'] }]
      }
    }
  end
  let(:config_snapshot) { Html2rss::Web::ConfigSnapshot.load(accounts_config) }

  let(:json_headers) { { 'CONTENT_TYPE' => 'application/json' } }
  let(:auth_headers) { json_headers.merge('HTTP_AUTHORIZATION' => "Bearer #{account[:token]}") }
  let(:json_body) { JSON.parse(last_response.body) }
  let(:json_feed_error) { JSON.parse(last_response.body).slice('version', 'title') }
  let(:feed_result) do
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: nil,
      ttl_seconds: 600,
      cache_key: 'feed_result:test',
      error_message: nil,
      empty_reason: nil
    )
  end

  after do
    header 'Accept', nil
  end

  before do
    allow(Html2rss::Web::LocalConfig).to receive_messages(global: config_snapshot.global, snapshot: config_snapshot)
    stub_const('Html2rss::FeedChannel', Class.new { attr_reader :ttl })
    stub_const('Html2rss::Feed', Class.new { attr_reader :channel })
    allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(feed_result)
    stub_feed_renderer
  end

  describe 'GET /create, /token, /result/:token' do # rubocop:disable RSpec/MultipleMemoizedHelpers
    it 'returns not found for create route', :aggregate_failures do
      get '/create'

      expect(last_response.status).to eq(404)
    end

    it 'answers a path with invalid bytes and still logs the request', :aggregate_failures do
      io = StringIO.new
      Html2rss::Web::AppLogger.log_to(io)
      get '/', {}, { 'PATH_INFO' => "/\xFF\xFE/x".b }

      expect(last_response.status).to be < 500
      expect(io.string).to include('"level":"WARN"').or include('"level":"INFO"')
    ensure
      Html2rss::Web::AppLogger.reset_logger!
    end

    it 'logs no part of a feed token for alternative path spellings', :aggregate_failures do
      io = StringIO.new
      Html2rss::Web::AppLogger.log_to(io)

      ['//api/v1/feeds/tokQ7zXk93', '/API/v1/feeds/tokQ7zXk93', '/api//v1/feeds/tokQ7zXk93'].each do |path|
        get '/', {}, { 'PATH_INFO' => path }
      end

      expect(io.string).to include('feed.render')
      expect(io.string).not_to include('tokQ7zXk93')
    ensure
      Html2rss::Web::AppLogger.reset_logger!
    end

    it 'returns not found for token route', :aggregate_failures do
      get '/token'

      expect(last_response.status).to eq(404)
    end

    it 'returns not found for result route', :aggregate_failures do
      get '/result/generated-token'

      expect(last_response.status).to eq(404)
    end

    it 'returns not found for SPA app routes in development mode', :aggregate_failures do
      ClimateControl.modify('RACK_ENV' => 'development') do
        get '/create'
        expect(last_response.status).to eq(404)

        get '/token'
        expect(last_response.status).to eq(404)

        get '/result/generated-token'
        expect(last_response.status).to eq(404)
      end
    end
  end

  describe 'GET /api/v1/feeds/:token' do # rubocop:disable RSpec/MultipleMemoizedHelpers
    it 'returns unauthorized for invalid tokens' do
      get '/api/v1/feeds/invalid-token', {}, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(401)
      expect(last_response.content_type).to include('text/plain')
      expect(last_response.body).to include('Invalid token')
    end

    it 'renders the XML feed with cache headers' do
      get "/api/v1/feeds/#{feed_token}", {}, { 'HTTP_HOST' => 'localhost:3000', 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
      cache_control = last_response.headers['Cache-Control']
      expect(cache_control).to include('max-age=600')
      expect(cache_control).to include('public')
      expect(last_response.body).to eq('<rss version="2.0"></rss>')
    end

    it 'accepts URL-escaped public feed tokens' do
      padded_feed_token = 'signed-public-token='
      encoded_padded_feed_token = CGI.escape(padded_feed_token)

      stub_escaped_feed_token(raw_token: padded_feed_token, encoded_token: encoded_padded_feed_token)

      get "/api/v1/feeds/#{encoded_padded_feed_token}", {}, { 'HTTP_ACCEPT' => 'application/xml' }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
    end

    it 'renders the JSON feed when requested by extension' do
      get "/api/v1/feeds/#{feed_token}.json"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/feed+json')
    end

    it 'renders the JSON feed when requested through Accept' do
      get "/api/v1/feeds/#{feed_token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }
      expect([last_response.status, last_response.headers['Content-Type']]).to eq([200, 'application/feed+json'])
      expect(last_response.headers['Cache-Control']).to include('max-age=600')
      expect(last_response.headers['Vary']).to include('Accept', 'Host')
    end

    it 'validates feed tokens after production-style env scrubbing', :aggregate_failures do
      capture_scrubbed_runtime_env(
        'RACK_ENV' => 'production',
        'HTML2RSS_SECRET_KEY' => 'scrubbed-secret-key-for-request-specs'
      ) do
        generated_token = Html2rss::Web::FeedToken.generate(account[:username], feed_url, strategy: 'default')
        get "/api/v1/feeds/#{generated_token}", {}, { 'HTTP_ACCEPT' => 'application/xml' }

        expect(ENV.fetch('HTML2RSS_SECRET_KEY', nil)).to be_nil
        expect(last_response.status).to eq(200)
        expect(last_response.headers['Content-Type']).to eq('application/xml')
      end
    end

    it 'prefers the path extension over Accept negotiation' do
      header 'Accept', 'application/feed+json'
      get "/api/v1/feeds/#{feed_token}.xml"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
    end

    it 'honors Accept quality values for feed negotiation' do
      header 'Accept', 'application/xml;q=1.0, application/feed+json;q=0.2'
      get "/api/v1/feeds/#{feed_token}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
    end

    it 'treats wildcard Accept as rss unless json is more specific' do
      header 'Accept', '*/*'
      get "/api/v1/feeds/#{feed_token}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
    end

    it 'ignores q=0 json feed media types during negotiation' do
      header 'Accept', 'application/feed+json;q=0, application/xml;q=0.4'
      get "/api/v1/feeds/#{feed_token}"

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/xml')
    end

    it 'serves HEAD requests for token feeds with negotiated headers only' do
      head "/api/v1/feeds/#{feed_token}", {}, { 'HTTP_ACCEPT' => 'application/feed+json' }

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/feed+json')
      expect(last_response.headers['Cache-Control']).to include('max-age=600')
      expect(last_response.body).to eq('')
    end

    it 'ignores query param strategy overrides' do
      header 'Accept', 'application/xml'
      get "/api/v1/feeds/#{feed_token}", { 'strategy' => 'invalid' }

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/xml')
    end

    it 'returns JSON Feed-shaped errors for invalid json feed tokens' do
      get '/api/v1/feeds/invalid-token.json'

      expect([last_response.status, last_response.headers['Content-Type'], last_response.body]).to eq(
        [401, 'text/plain; charset=utf-8', 'Failed to generate feed: Invalid token']
      )
    end

    it 'returns 422 when extraction yields an empty feed warning', :aggregate_failures do
      unique_empty_url = "#{feed_url}/empty-warning"
      empty_token = Html2rss::Web::FeedToken.generate(account[:username], unique_empty_url, strategy: 'default')
      stub_empty_feed_warning_result

      get "/api/v1/feeds/#{empty_token}.json"

      expect(last_response.status).to eq(422)
      expect(last_response.headers['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(last_response.body).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    end

    # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
    def stub_escaped_feed_token(raw_token:, encoded_token:)
      escaped_token_payload = instance_double(
        Html2rss::Web::FeedToken,
        url: feed_url,
        username: account[:username],
        strategy: 'default',
        selectors: nil,
        options: nil,
        customize_version: nil
      )

      allow(Html2rss::Web::FeedToken::Codec).to receive(:decode).with(raw_token).and_return(escaped_token_payload)
      allow(Html2rss::Web::FeedToken::Codec).to receive(:decode).with(encoded_token).and_return(nil)
      allow(Html2rss::Web::FeedToken::Signer)
        .to receive(:validate_decoded).with(escaped_token_payload, feed_url, anything)
        .and_return(escaped_token_payload)
    end

    # @return [void]
    def stub_empty_feed_warning_result
      Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(
        Html2rss::Web::Feeds::Contracts::RenderResult.new(
          status: :empty,
          payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
            feed: nil,
            site_title: feed_url,
            url: feed_url
          ),
          ttl_seconds: 600,
          cache_key: 'feed_result:empty',
          decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
          empty_reason: 'feed_empty'
        )
      )
    end
    # rubocop:enable Metrics/AbcSize, Metrics/MethodLength
  end

  describe 'POST /api/v1/feeds' do # rubocop:disable RSpec/MultipleMemoizedHelpers
    let(:request_payload) do
      {
        url: feed_url
      }
    end

    let(:created_metadata) do
      Html2rss::Web::Api::V1::FeedMetadata::Metadata.new(
        id: 'feed-123',
        name: 'Example Feed',
        url: feed_url,
        username: account[:username],
        feed_token: feed_token,
        public_url: "/api/v1/feeds/#{feed_token}",
        json_public_url: "/api/v1/feeds/#{feed_token}.json"
      )
    end

    before do
      allow(Html2rss::Web::Api::V1::FeedMetadata).to receive(:build).and_return(created_metadata)
    end

    context 'without authentication' do # rubocop:disable RSpec/MultipleMemoizedHelpers
      it 'requires authentication' do
        post '/api/v1/feeds', request_payload.to_json, json_headers

        expect(last_response.status).to eq(401)
        expect(last_response.content_type).to include('application/json')
        expect(json_body).to include(
          'error' => include(
            'code' => 'UNAUTHORIZED',
            'kind' => 'auth',
            'retryable' => false,
            'next_action' => 'enter_token',
            'retry_action' => 'none'
          )
        )
      end
    end

    context 'with authenticated account' do # rubocop:disable RSpec/MultipleMemoizedHelpers
      it 'returns bad request when JSON payload is invalid' do
        post '/api/v1/feeds', '{ invalid', auth_headers

        expect(last_response.status).to eq(400)
        expect(last_response.content_type).to include('application/json')
        expect(json_body).to include(
          'error' => include(
            'message' => 'Invalid JSON payload',
            'kind' => 'input',
            'retryable' => false,
            'next_action' => 'correct_input',
            'retry_action' => 'none'
          )
        )
      end

      it 'returns bad request when URL is missing' do
        post '/api/v1/feeds', request_payload.merge(url: '').to_json, auth_headers

        expect(last_response.status).to eq(400)
        expect(json_body).to include(
          'error' => include(
            'message' => 'URL parameter is required',
            'kind' => 'input',
            'retryable' => false,
            'next_action' => 'correct_input',
            'retry_action' => 'none'
          )
        )
      end

      it 'returns forbidden when URL is not allowed for account' do
        allow(Html2rss::Web::UrlValidator).to receive(:url_allowed?).and_return(false)

        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect(last_response.status).to eq(403)
        expect(json_body).to include(
          'error' => include(
            'message' => 'URL not allowed for this account',
            'kind' => 'input',
            'retryable' => false,
            'next_action' => 'correct_input',
            'retry_action' => 'none'
          )
        )
      end

      it 'returns error when feed creation fails' do
        allow(Html2rss::Web::FeedToken).to receive(:generate).and_return(nil)

        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect(last_response.status).to eq(500)
        expect(json_body).to include(
          'error' => include(
            'message' => 'Failed to create feed',
            'kind' => 'server',
            'retryable' => true,
            'next_action' => 'retry',
            'retry_action' => 'primary'
          )
        )
      end

      it 'returns corrective extraction-empty failure when extraction is empty', :aggregate_failures do
        stub_create_service_result(
          status: :empty,
          decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
          cache_key: 'feed_result:create-empty',
          empty_reason: 'content_extraction_empty'
        )

        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect(last_response.status).to eq(422)
        expect(json_body).to include('error' => include(extraction_empty_error_fields))
      end

      it 'preserves blocked-surface Decision on create fail-closed', :aggregate_failures do
        stub_create_service_result(
          status: :empty,
          decision: Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE,
          cache_key: 'feed_result:create-blocked',
          empty_reason: 'content_extraction_empty'
        )

        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect_blocked_surface_create_error
      end

      it 'does not leak internal error_message on create hard failure', :aggregate_failures do
        stub_create_service_result(
          status: :error,
          decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
          cache_key: 'feed_result:create-error',
          error_message: 'upstream secret details'
        )

        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect(last_response.status).to eq(500)
        expect(json_body.dig('error', 'message')).to eq('Internal Server Error')
        expect(last_response.body).not_to include('upstream secret details')
      end

      %w[http://[::ffff:127.0.0.1]/ http://[::ffff:10.0.0.1]/].each do |mapped_url|
        it "rejects IPv4-mapped IPv6 target #{mapped_url} as a private network", :aggregate_failures do
          allow(Html2rss::Web::Feeds::Service).to receive(:call).and_call_original
          admin_headers = json_headers.merge('HTTP_AUTHORIZATION' => 'Bearer admin-token-xyz789')

          post '/api/v1/feeds', { url: mapped_url }.to_json, admin_headers

          expect(last_response.status).to eq(403)
          expect(json_body).to include(
            'error' => include(
              'code' => Html2rss::Web::ErrorClassifier::Decisions::PRIVATE_NETWORK_DENIED.code,
              'message' => Html2rss::Web::ErrorClassifier::Decisions::PRIVATE_NETWORK_DENIED.message
            )
          )
        end
      end

      it 'returns created feed metadata' do
        post '/api/v1/feeds', request_payload.to_json, auth_headers

        expect(last_response.status).to eq(201)
        expect(json_body).to include('success' => true)
        expect(json_body.dig('data', 'feed')).to include(
          'id' => 'feed-123',
          'url' => feed_url,
          'feed_token' => feed_token,
          'public_url' => "/api/v1/feeds/#{feed_token}",
          'json_public_url' => "/api/v1/feeds/#{feed_token}.json"
        )
        expect(json_body.dig('data', 'feed')).not_to have_key('strategy')
        expect(json_body.fetch('data')).not_to have_key('conversion')
      end
    end
  end

  # @return [Hash{String=>Object}]
  def extraction_empty_error_fields
    {
      'code' => Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.code,
      'message' => Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message,
      'kind' => 'input',
      'retryable' => false,
      'next_action' => 'correct_input',
      'retry_action' => 'none'
    }
  end

  # @param attrs [Hash{Symbol=>Object}]
  # @return [void]
  def stub_create_service_result(**attrs)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(
      Html2rss::Web::Feeds::Contracts::RenderResult.new(ttl_seconds: 600, **attrs)
    )
  end

  # @return [void]
  def expect_blocked_surface_create_error
    expect(last_response.status).to eq(422)
    expect(json_body).to include(
      'error' => include(
        'code' => Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE.code,
        'message' => Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE.message
      )
    )
  end
end
