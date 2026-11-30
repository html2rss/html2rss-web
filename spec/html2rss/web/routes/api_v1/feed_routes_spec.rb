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

  describe 'other requests under /api/v1/feeds' do
    it 'responds with the JSON not-found error for GET without a token', :aggregate_failures do
      get '/api/v1/feeds'

      expect(last_response.status).to eq(404)
      expect(JSON.parse(last_response.body)).to include('success' => false)
      expect(responder).not_to have_received(:call)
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
