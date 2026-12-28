# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

# Full stack: token route, Responder, Service, Cache and Renderer; only the core scrape and the clock are stubbed.
RSpec.describe 'GET /api/v1/feeds/:token resilience', type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:token) { Html2rss::Web::FeedToken.generate('admin', 'https://example.com/articles', strategy: 'default') }
  let(:ttl) { Html2rss::Web::Feeds::SourceResolver::TOKEN_TTL_SECONDS }
  let(:now) { Time.utc(2026, 12, 28, 12) }
  let(:good_feed) do
    link_header_feed_double.tap { allow(it).to receive(:channel_title).and_return('Example') }
  end

  around do |example|
    ClimateControl.modify(AUTO_SOURCE_ENABLED: 'true') { example.run }
  end

  before do
    Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
    allow(Html2rss::Web::Observability).to receive(:emit).and_call_original
    scrape_returns(good_feed)
    fetch_feed_at(now)
  end

  def scrape_returns(feed) = allow(Html2rss).to receive(:feed_result).and_return(feed)
  def scrape_raises(error) = allow(Html2rss).to receive(:feed_result).and_raise(error)

  def fetch_feed_at(time, headers = {})
    allow(Time).to receive(:now).and_return(time)
    get "/api/v1/feeds/#{token}.xml", {}, headers
    last_response
  end

  def have_logged_stale_event
    have_received(:emit).with(hash_including(details: hash_including(event: 'stale_served')))
  end

  describe 'stale if error' do
    it 'serves the last good body, marked stale, when the refetch fails with a server error within one TTL',
       :aggregate_failures do
      scrape_raises(Html2rss::FetchError.new('connection refused'))
      response = fetch_feed_at(now + ttl + 1)

      expect(response.status).to eq(200)
      expect(response.body).to eq(good_feed.to_rss.to_s)
      expect(response.headers['X-Html2rss-Stale']).to eq('true')
      expect(response.headers['Cache-Control']).to eq('max-age=0,must-revalidate')
      expect(Html2rss::Web::Observability).to have_logged_stale_event
    end

    it 'returns the server error once the stale window of one TTL has passed', :aggregate_failures do
      scrape_raises(Html2rss::FetchError.new('connection refused'))
      response = fetch_feed_at(now + (2 * ttl))

      expect(response.status).to eq(502)
      expect(response.headers['X-Html2rss-Stale']).to be_nil
      expect(Html2rss::Web::Observability).not_to have_logged_stale_event
    end

    it 'does not stand in for a client-error refetch', :aggregate_failures do
      scrape_raises(Html2rss::NoItemsError.new('no items'))
      response = fetch_feed_at(now + ttl + 1)

      expect(response.status).to eq(422)
      expect(response.headers['X-Html2rss-Stale']).to be_nil
      expect(Html2rss::Web::Observability).not_to have_logged_stale_event
    end
  end

  describe 'conditional GET' do
    let(:etag) { last_response.headers['ETag'] }

    it 'answers a matching If-None-Match with 304, no body, and the 200 validators and Cache-Control',
       :aggregate_failures do
      first_etag = etag
      cache_control = last_response.headers['Cache-Control']
      response = fetch_feed_at(now + 1, 'HTTP_IF_NONE_MATCH' => first_etag)

      expect(response.status).to eq(304)
      expect(response.body).to be_empty
      expect(response.headers['ETag']).to eq(first_etag)
      expect(response.headers['Cache-Control']).to eq(cache_control)
    end

    it 'answers a non-matching If-None-Match with 200 and the ETag', :aggregate_failures do
      first_etag = etag
      response = fetch_feed_at(now + 1, 'HTTP_IF_NONE_MATCH' => '"something-else"')

      expect(first_etag).to match(/\A"\h{64}"\z/)
      expect(response.status).to eq(200)
      expect(response.body).not_to be_empty
      expect(response.headers['ETag']).to eq(first_etag)
    end

    it 'keeps the ETag of a stale copy, so a reader holding it gets 304', :aggregate_failures do
      first_etag = etag
      scrape_raises(Html2rss::FetchError.new('connection refused'))
      response = fetch_feed_at(now + ttl + 1, 'HTTP_IF_NONE_MATCH' => first_etag)

      expect(response.status).to eq(304)
      expect(response.headers['X-Html2rss-Stale']).to eq('true')
    end
  end
end
