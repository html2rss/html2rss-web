# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Routes::FeedPages, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  describe '.feed_path?' do
    it 'accepts extensionless names and json, xml and rss feed names', :aggregate_failures do
      %w[/news /news.json /news.xml /news.rss /a.b.json /.json].each do |path|
        expect(described_class.feed_path?(path)).to be(true), path
      end
    end

    it 'rejects the root, empty paths and other file extensions', :aggregate_failures do
      ['/', '', '/news.txt', '/news.json.bak', '/news.', '/.hidden', '/a.b'].each do |path|
        expect(described_class.feed_path?(path)).to be(false), path
      end
    end

    it 'strips only the leading slash and accepts nil-like input', :aggregate_failures do
      expect(described_class.feed_path?('news')).to be(true)
      expect(described_class.feed_path?(nil)).to be(false)
      expect(described_class.feed_path?('//')).to be(true)
      expect(described_class.feed_path?('/a/b.txt')).to be(false)
    end
  end

  describe 'static feed routes' do
    let(:responder) { Html2rss::Web::Feeds::Responder }

    before { allow(responder).to receive(:call).and_return('static-feed') }

    it 'serves feed paths through the responder with the bare feed name', :aggregate_failures do
      get '/news.rss'

      expect(last_response.status).to eq(200)
      expect(last_response.body).to eq('static-feed')
      expect(responder).to have_received(:call)
        .with(request: kind_of(Roda::RodaRequest), target_kind: :static, identifier: 'news.rss').once
    end

    it 'keeps nested names intact', :aggregate_failures do
      get '/apple.com/newsroom.json'

      expect(responder).to have_received(:call).with(hash_including(identifier: 'apple.com/newsroom.json'))
    end

    it 'marks the request as a feed target' do
      allow(responder).to receive(:call) { |request:, **| request.env[Html2rss::Web::RequestTarget::ENV_KEY].to_s }

      get '/news'

      expect(last_response.body).to eq('feed')
    end

    it 'does not hand non-feed paths to the responder', :aggregate_failures do
      get '/robots.txt'

      expect(responder).not_to have_received(:call)
    end

    it 'does not serve non-GET requests as feeds', :aggregate_failures do
      post '/news'

      expect(last_response.status).not_to eq(200)
      expect(responder).not_to have_received(:call)
    end

    it 'serves the index page at the root instead of a feed', :aggregate_failures do
      get '/'

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('text/html')
      expect(last_response.body).to include('html2rss')
      expect(responder).not_to have_received(:call)
    end

    it 'does not serve the index page on non-GET root requests', :aggregate_failures do
      post '/'

      expect(last_response.status).not_to eq(200)
    end
  end

  describe '.call' do
    let(:responder) { Html2rss::Web::Feeds::Responder }
    let(:app) do
      renderer = ->(router) { "index:#{router.path_info}" }
      Class.new(Roda) do
        route { |r| Html2rss::Web::Routes::FeedPages.call(r, index_renderer: renderer) }
      end.app
    end

    before { allow(responder).to receive(:call).and_return('static-feed') }

    it 'renders the index through the injected renderer for GET /', :aggregate_failures do
      get '/'

      expect(last_response.body).to eq('index:/')
      expect(responder).not_to have_received(:call)
    end

    it 'serves feed paths for GET requests with the routed request', :aggregate_failures do
      get '/news.xml'

      expect(last_response.body).to eq('static-feed')
      expect(responder).to have_received(:call)
        .with(request: kind_of(Roda::RodaRequest), target_kind: :static, identifier: 'news.xml').once
    end

    it 'leaves non-feed GET paths unanswered', :aggregate_failures do
      get '/robots.txt'

      expect(last_response.status).to eq(404)
      expect(responder).not_to have_received(:call)
    end

    it 'answers neither the index nor feeds for POST', :aggregate_failures do
      post '/'
      expect(last_response.status).to eq(404)

      post '/news'
      expect(last_response.status).to eq(404)
      expect(responder).not_to have_received(:call)
    end

    it 'strips only the leading slash from the identifier' do
      get '/a/b.rss'

      expect(responder).to have_received(:call).with(hash_including(identifier: 'a/b.rss'))
    end
  end
end
