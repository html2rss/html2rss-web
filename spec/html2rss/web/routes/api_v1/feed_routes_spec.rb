# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Routes::ApiV1::FeedRoutes, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:responder) { Html2rss::Web::Feeds::Responder }
  let(:create_feed) { Html2rss::Web::Api::V1::CreateFeed }

  before do
    allow(responder).to receive(:call).and_return('feed-body')
    allow(create_feed).to receive(:call).and_return({ success: true, data: { created: 1 } })
  end

  describe 'GET /api/v1/feeds/:token' do
    it 'delegates to the feed responder with the token target', :aggregate_failures do
      get '/api/v1/feeds/some-token'

      expect(last_response.status).to eq(200)
      expect(last_response.body).to eq('feed-body')
      expect(responder).to have_received(:call)
        .with(request: kind_of(Roda::RodaRequest), target_kind: :token, identifier: 'some-token').once
    end

    it 'marks the request as a feed target even though it lives under the API' do
      allow(responder).to receive(:call) { |request:, **| request.env[Html2rss::Web::RequestTarget::ENV_KEY].to_s }

      get '/api/v1/feeds/some-token'

      expect(last_response.body).to eq('feed')
    end

    it 'passes the whole final segment, extension included', :aggregate_failures do
      get '/api/v1/feeds/some-token.json'

      expect(responder).to have_received(:call).with(hash_including(identifier: 'some-token.json'))
    end

    it 'does not answer nested paths as a token', :aggregate_failures do
      get '/api/v1/feeds/some-token/extra'

      expect(last_response.status).to eq(404)
      expect(responder).not_to have_received(:call)
    end
  end

  describe 'POST /api/v1/feeds' do
    it 'renders the CreateFeed payload as JSON', :aggregate_failures do
      post '/api/v1/feeds'

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/json')
      expect(JSON.parse(last_response.body)).to eq('success' => true, 'data' => { 'created' => 1 })
      expect(create_feed).to have_received(:call).with(kind_of(Roda::RodaRequest)).once
      expect(responder).not_to have_received(:call)
    end
  end

  describe 'Customize actions' do
    it 'maps each path to its handler' do
      expect(described_class::CUSTOMIZE_HANDLERS).to eq(
        'validate' => Html2rss::Web::Api::V1::Customize::Validate,
        'preview' => Html2rss::Web::Api::V1::Customize::Preview,
        'suggestions' => Html2rss::Web::Api::V1::Customize::Suggestions
      )
    end

    described_class::CUSTOMIZE_HANDLERS.each do |path, handler|
      it "serves POST /api/v1/feeds/#{path} as JSON from #{handler.name.split('::').last}", :aggregate_failures do
        allow(handler).to receive(:call).and_return({ success: true, data: { routed: path } })

        post "/api/v1/feeds/#{path}", '{}'

        expect(JSON.parse(last_response.body)).to eq('success' => true, 'data' => { 'routed' => path })
        expect(handler).to have_received(:call).with(kind_of(Roda::RodaRequest)).once
        expect(create_feed).not_to have_received(:call)
      end
    end

    described_class::CUSTOMIZE_HANDLERS.each_key do |path|
      it "answers GET /api/v1/feeds/#{path} with method not allowed instead of rendering it as a token",
         :aggregate_failures do
        get "/api/v1/feeds/#{path}"

        expect(last_response.status).to eq(405)
        expect(last_response.headers['Allow']).to eq('POST')
        expect(responder).not_to have_received(:call)
      end
    end

    it 'tells Customize actions and live fetches apart from feed tokens', :aggregate_failures do
      expect(described_class::CUSTOMIZE_HANDLERS.keys.map { described_class.customize_path?("/api/v1/feeds/#{it}") })
        .to all(be(true))
      expect(described_class.customize_path?('/api/v1/feeds/some-token')).to be(false)
      live_paths = %w[/api/v1/feeds /api/v1/feeds/preview /api/v1/feeds/suggestions]
      expect(live_paths.map { described_class.live_fetch_path?(it) }).to all(be(true))
      expect(described_class.live_fetch_path?('/api/v1/feeds/validate')).to be(false)
    end

    %w[validate preview suggest_selectors].each do |path|
      it "no longer serves the retired POST /api/v1/refine/#{path}" do
        post "/api/v1/refine/#{path}", '{}'

        expect(last_response.status).to eq(404)
      end
    end
  end

  describe 'other requests under /api/v1/feeds' do
    it 'answers GET without a token with method not allowed', :aggregate_failures do
      get '/api/v1/feeds'

      expect(last_response.status).to eq(405)
      expect(last_response.headers['Allow']).to eq('POST')
      expect(responder).not_to have_received(:call)
      expect(create_feed).not_to have_received(:call)
    end

    it 'answers POST to a token path with method not allowed instead of creating a feed', :aggregate_failures do
      post '/api/v1/feeds/nope', '{}'

      expect(last_response.status).to eq(405)
      expect(last_response.headers['Allow']).to eq('GET')
      expect(create_feed).not_to have_received(:call)
    end

    it 'answers POST below a token path with not found', :aggregate_failures do
      post '/api/v1/feeds/some-token/extra', '{}'

      expect(last_response.status).to eq(404)
      expect(create_feed).not_to have_received(:call)
    end

    it 'responds with method not allowed for unsupported methods', :aggregate_failures do
      delete '/api/v1/feeds/some-token'

      expect(last_response.status).to eq(405)
      expect(responder).not_to have_received(:call)
      expect(create_feed).not_to have_received(:call)
    end
  end
end
