# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

# Full stack: one request ID runs from the middleware through every core scrape; only core is stubbed.
RSpec.describe 'request ID correlation', type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:page_url) { 'https://example.com/articles' }
  let(:token) { Html2rss::Web::FeedToken.generate('admin', page_url, strategy: 'default') }

  around do |example|
    ClimateControl.modify(AUTO_SOURCE_ENABLED: 'true', CUSTOMIZE_ENABLED: 'true') { example.run }
  end

  before { Html2rss::Web::Feeds::Cache.clear!(reason: 'spec') }

  def fetch_feed(request_id)
    get "/api/v1/feeds/#{token}.xml", {}, { 'HTTP_X_REQUEST_ID' => request_id }
    last_response
  end

  def post_json(path, payload, request_id)
    header 'Authorization', 'Bearer CHANGE_ME_ADMIN_TOKEN'
    header 'Content-Type', 'application/json'
    post path, payload.to_json, { 'HTTP_X_REQUEST_ID' => request_id }
  end

  # A feed whose scrape carries the scraper ID core derived from +request_id+.
  def feed_scraped_for(request_id)
    status = instance_double(
      Html2rss::Status, selected_strategy: :botasaurus, to_h: {},
                        strategy_attempts: [{ strategy: :botasaurus, items_count: 1,
                                              transport_meta: { 'request_id' => "#{request_id}.0a1b2c3d" } }]
    )
    link_header_feed_double.tap do |feed|
      allow(feed).to receive_messages(status:, channel_title: 'Example')
    end
  end

  describe 'feed render' do
    it 'passes a valid inbound X-Request-Id to core' do
      allow(Html2rss).to receive(:feed_result).and_return(feed_scraped_for('proxy-abc'))
      fetch_feed('proxy-abc')

      expect(Html2rss).to have_received(:feed_result).with(anything, request_id: 'proxy-abc')
    end

    it 'mints an ID within core\'s rule for an invalid or over-long inbound one', :aggregate_failures do
      allow(Html2rss).to receive(:feed_result).and_return(feed_scraped_for('x'))

      ["bad id\r\n", 'r' * 120].each do |inbound|
        Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
        response = fetch_feed(inbound)

        minted = response['X-Request-Id']
        expect(minted).to match(Html2rss::RequestService::Context::REQUEST_ID_FORMAT)
        expect(minted).not_to eq(inbound)
        expect(Html2rss).to have_received(:feed_result).with(anything, request_id: minted)
      end
    end

    it 'echoes the scraper ID to the request that scraped and not to a later cache hit', :aggregate_failures do
      allow(Html2rss).to receive(:feed_result).and_return(feed_scraped_for('first'))

      expect(fetch_feed('first')['X-Html2rss-Request-Id']).to eq('first.0a1b2c3d')
      cached = fetch_feed('second')
      expect(cached.status).to eq(200)
      expect(cached['X-Html2rss-Request-Id']).to be_nil
      expect(Html2rss).to have_received(:feed_result).once
    end

    it 'keeps the scraper ID off a cache hit that repeats the inbound ID', :aggregate_failures do
      allow(Html2rss).to receive(:feed_result).and_return(feed_scraped_for('same'))

      expect(fetch_feed('same')['X-Html2rss-Request-Id']).to eq('same.0a1b2c3d')
      expect(fetch_feed('same')['X-Html2rss-Request-Id']).to be_nil
    end
  end

  describe 'coalesced feed render' do
    # Two concurrent renders of one feed: the first runs the scrape, the second waits on it.
    def concurrent_fetches(leader_id, waiter_id)
      allow(Html2rss).to receive(:feed_result) do
        sleep 0.05
        feed_scraped_for(leader_id)
      end
      mock = Rack::MockRequest.new(app)
      Async do |task|
        [leader_id, waiter_id].map do |id|
          task.async { mock.get("/api/v1/feeds/#{token}.xml", 'HTTP_X_REQUEST_ID' => id) }
        end.map(&:wait)
      end.wait
    end

    it 'gives a waiter no scraper ID, whether it repeats the leader ID or not', :aggregate_failures do
      [%w[lead lead], %w[lead other]].each do |leader_id, waiter_id|
        Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
        leader, waiter = concurrent_fetches(leader_id, waiter_id)

        expect(leader['X-Html2rss-Request-Id']).to eq('lead.0a1b2c3d')
        expect(waiter.status).to eq(200)
        expect(waiter['X-Html2rss-Request-Id']).to be_nil
      end
      expect(Html2rss).to have_received(:feed_result).twice
    end
  end

  describe 'feed creation and Customize preview' do
    before { allow(Html2rss).to receive(:test).and_raise(Html2rss::FetchError.new('connection refused')) }

    it 'passes the request ID to the run behind feed creation' do
      post_json('/api/v1/feeds', { url: page_url }, 'create-1')

      expect(Html2rss).to have_received(:test).with(anything, hash_including(request_id: 'create-1'))
    end

    it 'passes the request ID to the Customize preview run' do
      post_json('/api/v1/feeds/preview', { url: page_url }, 'preview-1')

      expect(Html2rss).to have_received(:test).with(anything, hash_including(request_id: 'preview-1'))
    end
  end
end
