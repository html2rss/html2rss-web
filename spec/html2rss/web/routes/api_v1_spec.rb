# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Routes::ApiV1, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  describe '.render_json' do
    it 'serializes the payload as a JSON string' do
      expect(described_class.render_json(a: [1, 'b'])).to eq('{"a":[1,"b"]}')
    end
  end

  describe '.call' do
    it 'answers unknown API paths with the JSON not-found error', :aggregate_failures do
      get '/api/v1/unknown'

      expect(last_response.status).to eq(404)
      expect(last_response.headers['Content-Type']).to eq('application/json')
      expect(JSON.parse(last_response.body)).to include('success' => false, 'error' => include('code' => 'NOT_FOUND'))
    end

    it 'keeps the JSON content type on successful API responses' do
      get '/api/v1/health/live'

      expect(last_response.headers['Content-Type']).to eq('application/json')
    end

    context 'with stubbed route handlers' do
      let(:responder) { Html2rss::Web::Feeds::Responder }

      before do
        allow(Html2rss::Web::Api::V1::Health).to receive(:live) { |router| { target: target_of(router) } }
        allow(Html2rss::Web::Api::V1::Strategies).to receive(:index) { |router| { target: target_of(router) } }
        allow(Html2rss::Web::Api::V1::Configs).to receive(:index) { |router| { target: target_of(router) } }
        allow(Html2rss::Web::Api::V1::CreateFeed).to receive(:call) { |router| { target: target_of(router) } }
        allow(responder).to receive(:call) { |request:, **| target_of(request) }
      end

      def target_of(router) = router.env[Html2rss::Web::RequestTarget::ENV_KEY].to_s

      it 'mounts every route group under the API target', :aggregate_failures do
        get '/api/v1/health/live'
        expect(JSON.parse(last_response.body)).to eq('target' => 'api')

        get '/api/v1/strategies'
        expect(JSON.parse(last_response.body)).to eq('target' => 'api')

        get '/api/v1/configs'
        expect(JSON.parse(last_response.body)).to eq('target' => 'api')

        post '/api/v1/feeds'
        expect(JSON.parse(last_response.body)).to eq('target' => 'api')
      end

      it 'lets the feed responder retarget feed rendering', :aggregate_failures do
        get '/api/v1/feeds/some-token'

        expect(last_response.body).to eq('feed')
      end

      it 'serves root metadata on the API root', :aggregate_failures do
        get '/api/v1'

        expect(JSON.parse(last_response.body)).to include('success' => true)
      end

      it 'answers OPTIONS on the configs route without invoking other handlers', :aggregate_failures do
        options '/api/v1/configs'

        expect(last_response.status).to eq(204)
        expect(Html2rss::Web::Api::V1::Configs).not_to have_received(:index)
      end
    end

    it 'does not claim non-API paths' do
      get '/api'

      expect(last_response.headers['Content-Type']).not_to eq('application/json')
    end
  end
end
