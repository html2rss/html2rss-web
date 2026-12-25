# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Browser navigations on feed URLs', type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:navigation) { { 'HTTP_SEC_FETCH_DEST' => 'document', 'HTTP_SEC_FETCH_MODE' => 'navigate' } }
  let(:fetch) { { 'HTTP_SEC_FETCH_DEST' => 'empty', 'HTTP_SEC_FETCH_MODE' => 'cors' } }
  let(:vary_fields) { last_response.headers['Vary'].split(', ') }
  let(:resolved_source) do
    Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
      source_kind: :static, cache_identity: 'news', generator_input: {}, ttl_seconds: 600,
      url: 'https://example.com/news', strategy: :default, feed_name: 'news',
      directory_defaults: {}, request_params: {}
    )
  end
  let(:ok_result) do
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok, payload: nil, ttl_seconds: 600, cache_key: 'feed_result:news'
    )
  end

  before do
    allow(Html2rss::Web::Feeds::SourceResolver).to receive(:call).and_return(resolved_source)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(ok_result)
    stub_feed_renderer
  end

  {
    '/news' => '/#/feed/news',
    '/news.rss' => '/#/feed/news',
    '/news.xml' => '/#/feed/news',
    '/news.json' => '/#/feed/news',
    '/example.com/news.rss' => '/#/feed/example.com/news',
    '/api/v1/feeds/some-token' => '/#/feed/api/v1/feeds/some-token',
    '/api/v1/feeds/some-token.rss' => '/#/feed/api/v1/feeds/some-token',
    '/api/v1/feeds/some-token.json' => '/#/feed/api/v1/feeds/some-token'
  }.each do |path, location|
    it "redirects a navigation to #{path} to the feed page without rendering", :aggregate_failures do
      get path, {}, navigation

      expect(last_response.status).to eq(303)
      expect(last_response.headers['Location']).to eq(location)
      expect(last_response.body).to be_empty
      expect(vary_fields).to include('Sec-Fetch-Dest', 'Sec-Fetch-Mode')
      expect(Html2rss::Web::Feeds::Service).not_to have_received(:call)
    end
  end

  it 'redirects navigations that end in an empty or failed feed', :aggregate_failures do
    allow(Html2rss::Web::Feeds::Service).to receive(:call)
      .and_raise(Html2rss::Web::InternalServerError)

    get '/news.rss', {}, navigation

    expect([last_response.status, last_response.headers['Location']]).to eq([303, '/#/feed/news'])
  end

  it 'redirects navigations to an unknown token without validating it' do
    get '/api/v1/feeds/not-a-token', {}, navigation

    expect([last_response.status, last_response.headers['Location']])
      .to eq([303, '/#/feed/api/v1/feeds/not-a-token'])
  end

  it 'serves the feed when a query string is present, because the hash route would drop it' do
    get '/news.rss?lang=de', {}, navigation

    expect(last_response.status).to eq(200)
  end

  describe 'requests that are not browser navigations' do
    [
      ['a fetch() call', { 'HTTP_SEC_FETCH_DEST' => 'empty', 'HTTP_SEC_FETCH_MODE' => 'cors' }],
      ['a feed reader without Sec-Fetch headers', { 'HTTP_USER_AGENT' => 'FeedReader/1.0' }],
      ['an iframe navigation', { 'HTTP_SEC_FETCH_DEST' => 'iframe', 'HTTP_SEC_FETCH_MODE' => 'navigate' }],
      ['a document request that is not a navigation',
       { 'HTTP_SEC_FETCH_DEST' => 'document', 'HTTP_SEC_FETCH_MODE' => 'cors' }]
    ].each do |name, headers|
      it "gets the feed bytes for #{name}", :aggregate_failures do
        get '/news.rss', {}, headers

        expect(last_response.status).to eq(200)
        expect(last_response.body).to eq('<rss version="2.0"></rss>')
        expect(vary_fields).to include('Accept', 'Sec-Fetch-Dest', 'Sec-Fetch-Mode')
      end
    end

    it 'sets Vary on empty feed responses', :aggregate_failures do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(
        Html2rss::Web::Feeds::Contracts::RenderResult.new(
          status: :empty, payload: nil, ttl_seconds: 0, cache_key: 'k', empty_reason: 'no_items',
          decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY
        )
      )

      get '/news.json', {}, fetch

      expect(last_response.status).to eq(422)
      expect(vary_fields).to include('Accept', 'Sec-Fetch-Dest', 'Sec-Fetch-Mode')
    end

    it 'sets Vary on error responses raised while resolving the feed', :aggregate_failures do
      allow(Html2rss::Web::Feeds::SourceResolver).to receive(:call).and_call_original

      get '/api/v1/feeds/invalid-token', {}, fetch

      expect(last_response.status).to eq(401)
      expect(vary_fields).to include('Sec-Fetch-Dest', 'Sec-Fetch-Mode')
    end
  end
end
