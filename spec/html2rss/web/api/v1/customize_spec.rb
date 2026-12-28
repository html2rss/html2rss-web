# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe 'api/v1 customize', openapi: { example_mode: :none }, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:admin_token) { 'CHANGE_ME_ADMIN_TOKEN' }
  let(:page_url) { 'https://example.com/articles' }
  let(:selectors) { { items: { selector: 'article' }, title: { selector: 'h2' } } }
  let(:customize_env) { { CUSTOMIZE_ENABLED: 'true', AUTO_SOURCE_ENABLED: 'true' } }

  # @param path [String]
  # @param payload [Hash]
  # @param token [String, nil]
  def customize_post(path, payload, token: admin_token)
    header 'Authorization', token ? "Bearer #{token}" : nil
    header 'Content-Type', 'application/json'
    ClimateControl.modify(customize_env) { post "/api/v1/feeds/#{path}", payload.to_json }
  end

  def data = JSON.parse(last_response.body).fetch('data')

  describe 'POST /api/v1/feeds/validate', openapi: {
    summary: 'Validate feed selectors', operation_id: 'validateFeedSelectors',
    tags: ['Feeds'], security: [{ 'BearerAuth' => [] }]
  } do
    it 'returns a successful report and exportable YAML', :aggregate_failures do
      customize_post('validate', { url: page_url, selectors: })

      expect(last_response.status).to eq(200)
      expect(data).to include('selectors' => JSON.parse(selectors.to_json))
      expect(data.dig('report', 'success')).to be(true)
      expect(YAML.safe_load(data.fetch('yaml'))).to include('channel' => { 'url' => page_url })
    end

    it 'reports schema failures as a 200 with issues', :aggregate_failures, openapi: false do
      customize_post('validate', { selectors: { items: { selector: '' } } })

      expect(last_response.status).to eq(200)
      expect(data).to include('selectors' => nil, 'yaml' => nil)
      expect(data.dig('report', 'success')).to be(false)
    end

    it 'requires selectors', openapi: false do
      customize_post('validate', { url: page_url })

      expect(last_response.status).to eq(400)
    end

    it 'rejects a malformed URL', openapi: false do
      customize_post('validate', { url: 'ftp://example.com', selectors: })

      expect(last_response.status).to eq(400)
    end

    it 'rejects a URL the account may not reach', openapi: false do
      allow(Html2rss::Web::UrlValidator).to receive(:url_allowed?).and_return(false)
      customize_post('validate', { url: page_url, selectors: })

      expect(last_response.status).to eq(403)
    end
  end

  describe 'POST /api/v1/feeds/preview', openapi: {
    summary: 'Preview an extraction', operation_id: 'previewFeed',
    tags: ['Feeds'], security: [{ 'BearerAuth' => [] }]
  } do
    let(:result) do
      Html2rss::Curation::Test::Result.new(
        success: true, item_count: 2, sample_items: [],
        items: [{ title: 'A', url: 'https://example.com/a', published_at: '2024-01-05T10:00:00+00:00',
                  description: 'Teaser', image: nil, categories: [] }],
        channel_title: 'Example', channel_url: page_url, strategy_used: :faraday, duration_seconds: 0.1,
        validation_issues: nil, error_message: nil, failure_kind: nil, rss: '<rss/>',
        quality_report: nil, enhance_compare: nil, response_body: '<html/>'
      )
    end

    before { allow(Html2rss).to receive(:test).and_return(result) }

    it 'previews with the expansion serving uses, without leaking the RSS', :aggregate_failures do
      customize_post('preview', { url: page_url, selectors: })

      expect(last_response.status).to eq(200)
      expect(Html2rss).to have_received(:test)
        .with(hash_including(channel: { url: page_url },
                             selectors:), min_items: 1, sample_limit: 100, request_id: kind_of(String))
      expect(data).to include('item_count' => 2, 'failure_kind' => nil)
      expect(data['sample_items']).to eq([{ 'title' => 'A', 'url' => 'https://example.com/a',
                                            'published_at' => '2024-01-05T10:00:00+00:00' }])
      expect(data).not_to have_key('rss')
    end

    it 'points at the native feed core found on the page', :aggregate_failures, openapi: false do
      report = Html2rss::Curation::Test::QualityReport.new(
        warnings: [:native_feed_present], metrics: { item_count: 2 },
        native_feed: 'https://example.com/feed.xml', defer_reason: :native_feed
      )
      allow(Html2rss).to receive(:test).and_return(result.with(quality_report: report))
      customize_post('preview', { url: page_url, selectors: })

      expect(data.fetch('quality_report')).to include('native_feed' => 'https://example.com/feed.xml',
                                                      'defer_reason' => 'native_feed')
    end

    it "passes core's fix for an enhance warning through as suggestions", :aggregate_failures, openapi: false do
      gains = { items_probed: 2, keys_added: {}, descriptions_added: 0, no_op: true }
      report = Html2rss::Curation::Test::QualityReport.new(
        warnings: [:enhance_no_op], metrics: { item_count: 2,
                                               enhance_gains: gains }, native_feed: nil, defer_reason: nil
      )
      allow(Html2rss).to receive(:test).and_return(result.with(quality_report: report))
      customize_post('preview', { url: page_url, selectors: { items: { selector: 'article', enhance: true } } })

      fix = data.dig('quality_report', 'suggestions', 'enhance_no_op', 0)
      expect(fix.fetch('patch')).to eq('selectors' => { 'items' => { 'enhance' => false } })
      expect(fix.fetch('summary')).to start_with('Turn off enhance')
    end

    it 'previews automatic extraction without selectors', :aggregate_failures, openapi: false do
      customize_post('preview', { url: page_url })

      expect(Html2rss).to have_received(:test).with(hash_including(auto_source: {}), min_items: 1, sample_limit: 100,
                                                                                     request_id: kind_of(String))
    end

    it 'previews the auto-source options a minted token would serve', :aggregate_failures, openapi: false do
      customize_post('preview', { url: page_url, auto_source: { cleanup: { keep_sponsored: true } },
                                  channel: { language: 'de', time_zone: 'Europe/Berlin' } })

      expect(last_response.status).to eq(200)
      expect(Html2rss).to have_received(:test).with(
        hash_including(auto_source: { cleanup: { keep_sponsored: true } },
                       channel: { language: 'de', time_zone: 'Europe/Berlin', url: page_url }),
        min_items: 1, sample_limit: 100, request_id: kind_of(String)
      )
    end

    it 'names the channel key core rejected', :aggregate_failures do
      customize_post('preview', { url: page_url, channel: { language: 'xx_invalid' } })

      error = JSON.parse(last_response.body).fetch('error')
      expect(last_response.status).to eq(400)
      expect(error).to include('code' => 'BAD_REQUEST',
                               'message' => 'channel.language [invalid_value] is in invalid format')
      expect(error['issues']).to eq([{ 'path' => %w[channel language], 'message' => 'is in invalid format' }])
      expect(Html2rss).not_to have_received(:test)
    end

    it 'rejects options the token gate rejects, naming keys only when core judged them', :aggregate_failures,
       openapi: false do
      { { channel: { time_zone: 'Mars/Olympus' } } => [%w[channel time_zone]],
        { auto_source: { cleanup: { keep_sponsored: 'yes' } } } => [%w[auto_source cleanup keep_sponsored]],
        { selectors:, auto_source: { cleanup: { keep_sponsored: true } } } => nil }.each do |payload, paths|
        customize_post('preview', { url: page_url, **payload })

        expect(last_response.status).to eq(400), payload.inspect
        expect(JSON.parse(last_response.body)['error']['issues']&.map { it['path'] }).to eq(paths), payload.inspect
      end
      expect(Html2rss).not_to have_received(:test)
    end

    {
      Html2rss::RequestService::PrivateNetworkDenied => [403, 'FORBIDDEN'],
      Html2rss::RequestService::BlockedSurfaceDetected => [422, 'BLOCKED_SURFACE'],
      Html2rss::RequestService::RequestTimedOut => [504, 'GATEWAY_TIMEOUT'],
      Html2rss::RequestService::DeterministicHttpStatus => [502, 'UPSTREAM_ERROR'],
      Html2rss::RequestService::ConnectionFailed => [502, 'UPSTREAM_UNREACHABLE'],
      Html2rss::RequestService::BotasaurusNotConfigured => [503, 'SCRAPER_UNCONFIGURED'],
      Html2rss::RequestService::BotasaurusConnectionFailed => [503, 'SCRAPER_UNAVAILABLE']
    }.each do |error_class, (status, code)|
      it "answers a #{error_class.name.split('::').last} fetch failure like create does", :aggregate_failures do
        allow(Html2rss).to receive(:test).and_return(result.with(success: false, failure_kind: :execution,
                                                                 error: error_class.new('fetch failed')))
        customize_post('preview', { url: page_url, selectors: })

        expect(last_response.status).to eq(status)
        expect(JSON.parse(last_response.body).dig('error', 'code')).to eq(code)
      end
    end

    it 'answers a fetch timeout with the JSON envelope in development too', :aggregate_failures, openapi: false do
      allow(Html2rss::Web::RuntimeEnv).to receive(:development?).and_return(true)
      allow(Html2rss).to receive(:test).and_return(
        result.with(success: false, failure_kind: :execution,
                    error: Html2rss::RequestService::RequestTimedOut.new('Request timed out'))
      )
      customize_post('preview', { url: page_url, strategy: 'default' })

      expect(last_response.status).to eq(504)
      expect(last_response.content_type).to include('application/json')
      expect(JSON.parse(last_response.body).dig('error', 'code')).to eq('GATEWAY_TIMEOUT')
    end

    it 'requires a URL', openapi: false do
      customize_post('preview', { selectors: })

      expect(last_response.status).to eq(400)
    end

    it 'needs auto-source for the live fetch', openapi: false do
      customize_env[:AUTO_SOURCE_ENABLED] = 'false'
      customize_post('preview', { url: page_url, selectors: })

      expect(last_response.status).to eq(403)
    end
  end

  describe 'POST /api/v1/feeds/preview with live extraction', openapi: false do
    let(:selectors) do
      { items: { selector: 'article' }, title: { selector: 'h2' }, url: { selector: 'a', extractor: 'href' } }
    end

    let(:page_html) do
      <<~HTML
        <html><body>
          <article><h2>Kept story</h2><a href="/kept">Read</a></article>
          <article><h2>Sponsored story</h2><a href="/sponsored">Read</a></article>
        </body></html>
      HTML
    end

    around { |example| VCR.turned_off { example.run } }

    before do
      # Core also probes sibling URLs such as /feed; only the page itself exists.
      stub_request(:get, %r{\Ahttps://example\.com/}).to_return(status: 404)
      stub_request(:get, page_url).to_return(status: 200, headers: { 'Content-Type' => 'text/html' }, body: page_html)
    end

    it 'drops items the signed filters exclude', :aggregate_failures do
      customize_post('preview', { url: page_url, selectors:,
                                  filters: { exclude: [{ field: 'title', contains: 'Sponsored' }] } })

      expect(last_response.status).to eq(200)
      expect(data.fetch('sample_items').map { it.fetch('title') }).to eq(['Kept story'])
    end

    context 'without selectors' do
      # Customize's page cache is process-wide, so this page needs a URL of its own.
      let(:page_url) { 'https://example.com/listing' }
      let(:page_html) do
        stories = (1..8).map do |n|
          "<li><h2><a href=\"/news/kept-story-#{n}\">Kept story number #{n} about the city</a></h2></li>"
        end
        sponsored = '<li><h2><a href="/news/sponsored-offer">Sponsored offer for the city readers</a></h2></li>'
        "<html><body><main><ul>#{stories.join}#{sponsored}</ul></main></body></html>"
      end

      it 'previews automatic extraction with options', :aggregate_failures do
        customize_post('preview', { url: page_url, strategy: 'default',
                                    filters: { exclude: [{ field: 'title', contains: 'Sponsored' }] } })

        expect(last_response.status).to eq(200)
        titles = data.fetch('sample_items').map { it.fetch('title') }
        expect(titles).to include('Kept story number 1 about the city')
        expect(titles.grep(/Sponsored/)).to be_empty
        expect(data.fetch('dom_outline')).to eq([])
      end

      it 'outlines the page when the selectors match nothing', :aggregate_failures do
        customize_post('preview', { url: page_url, strategy: 'default',
                                    selectors: { items: { selector: 'article.missing' } } })

        expect(last_response.status).to eq(200)
        expect(data.fetch('item_count')).to eq(0)
        expect(data.fetch('dom_outline').first).to include('selector', 'count', 'sample')
      end
    end

    context 'with a page automatic extraction cannot read' do
      let(:page_url) { 'https://example.com/empty' }
      let(:page_html) { '<html><body><main><p>Nothing to list here.</p></main></body></html>' }

      it 'explains the empty extraction', :aggregate_failures do
        customize_post('preview', { url: page_url, strategy: 'default' })

        expect(last_response.status).to eq(200)
        expect(data.fetch('failure')).to include('kind' => 'empty', 'code' => 'EXTRACTION_EMPTY')
      end
    end

    it 'keeps every item without filters' do
      customize_post('preview', { url: page_url, selectors: })

      expect(data.fetch('sample_items').map { it.fetch('title') }).to eq(['Kept story', 'Sponsored story'])
    end
  end

  describe 'POST /api/v1/feeds/suggestions', openapi: {
    summary: 'Suggest selectors', operation_id: 'suggestFeedSelectors',
    tags: ['Feeds'], security: [{ 'BearerAuth' => [] }]
  } do
    let(:captured) do
      instance_double(
        Html2rss::Curation::Capture::CaptureResult,
        candidates: { items: [{ selector: 'article', enhance: true, sample: 'Hello', extra: 1 }],
                      title: [{ selector: 'h2', sample: 'Hello' }] },
        segment_strategy: :dom, selected_strategy: :default, admission_drops: { 'short' => 1 },
        dom_outline: [{ selector: 'div.card', count: 3, sample: 'Hello' }]
      )
    end

    before { allow(Html2rss).to receive(:capture).and_return(captured) }

    it 'returns ranked buckets, empty when the gem found none', :aggregate_failures do
      customize_post('suggestions', { url: page_url, items_selector: ' article ' })

      expect(Html2rss).to have_received(:capture).with(page_url, strategy: :auto, items_selector: 'article',
                                                                 request: { botasaurus: { caller: 'create' } })
      expect(data).to eq(
        'candidates' => {
          'items' => [{ 'selector' => 'article', 'enhance' => true, 'sample' => 'Hello' }],
          'title' => [{ 'selector' => 'h2', 'sample' => 'Hello' }], 'link' => [], 'published' => []
        },
        'strategy' => 'default', 'segment_strategy' => 'dom', 'admission_drops' => { 'short' => 1 },
        'dom_outline' => [{ 'selector' => 'div.card', 'count' => 3, 'sample' => 'Hello' }]
      )
    end

    it 'passes no hint when blank', openapi: false do
      customize_post('suggestions', { url: page_url })

      expect(Html2rss).to have_received(:capture).with(page_url, strategy: :auto, items_selector: nil,
                                                                 request: { botasaurus: { caller: 'create' } })
    end

    it 'rejects an over-long hint', openapi: false do
      customize_post('suggestions', { url: page_url, items_selector: 'a' * 257 })

      expect(last_response.status).to eq(400)
    end

    {
      Html2rss::RequestService::DeterministicHttpStatus => [502, 'UPSTREAM_ERROR'],
      Html2rss::RequestService::ConnectionFailed => [502, 'UPSTREAM_UNREACHABLE'],
      Html2rss::RequestService::BotasaurusNotConfigured => [503, 'SCRAPER_UNCONFIGURED'],
      Html2rss::RequestService::BotasaurusConnectionFailed => [503, 'SCRAPER_UNAVAILABLE'],
      Html2rss::RequestService::RequestBudgetExceeded => [422, 'FETCH_LIMIT_EXCEEDED']
    }.each do |error_class, (status, code)|
      it "answers a #{error_class.name.split('::').last} capture failure", :aggregate_failures do
        allow(Html2rss).to receive(:capture).and_raise(error_class.new('fetch failed'))
        customize_post('suggestions', { url: page_url })

        expect(last_response.status).to eq(status)
        expect(JSON.parse(last_response.body).dig('error', 'code')).to eq(code)
      end
    end
  end

  {
    'validate' => { payload: { selectors: { items: { selector: 'a' } } },
                    openapi: { summary: 'Validate feed selectors', operation_id: 'validateFeedSelectors' } },
    'preview' => { payload: { url: 'https://example.com/articles' },
                   openapi: { summary: 'Preview an extraction', operation_id: 'previewFeed' } },
    'suggestions' => { payload: { url: 'https://example.com/articles' }, live: :capture,
                       openapi: { summary: 'Suggest selectors', operation_id: 'suggestFeedSelectors' } }
  }.each do |customize_path, config|
    openapi = { **config.fetch(:openapi), tags: ['Feeds'], security: [{ 'BearerAuth' => [] }] }
    describe "POST /api/v1/feeds/#{customize_path} errors", customize: config.merge(path: customize_path), openapi: do
      def path = self.class.metadata.dig(:customize, :path)
      def payload = self.class.metadata.dig(:customize, :payload)

      it 'requires authentication' do
        customize_post(path, payload, token: nil)

        expect(last_response.status).to eq(401)
        expect(JSON.parse(last_response.body).dig('error', 'message')).to eq('Authentication required')
      end

      it 'is forbidden while the customize is disabled' do
        customize_env[:CUSTOMIZE_ENABLED] = 'false'
        customize_post(path, payload)

        expect(last_response.status).to eq(403)
        expect(JSON.parse(last_response.body).dig('error', 'message')).to eq('Customize is disabled')
      end

      it 'rejects a malformed body' do
        header 'Authorization', "Bearer #{admin_token}"
        header 'Content-Type', 'application/json'
        ClimateControl.modify(customize_env) { post "/api/v1/feeds/#{path}", '[1]' }

        expect(last_response.status).to eq(400)
      end

      it 'is rate limited', :aggregate_failures do
        allow(Html2rss::Web::Flags).to receive_messages(rate_limit_enabled?: true, rate_limit_max_requests: 1,
                                                        rate_limit_window_seconds: 60)
        allow(Html2rss).to receive_messages(test: nil, capture: nil)
        2.times { customize_post(path, payload, token: nil) }

        expect(last_response.status).to eq(429)
        expect(last_response.headers['Retry-After']).not_to be_nil
        expect(last_response.headers['Content-Type']).to start_with('application/json')
        expect(JSON.parse(last_response.body)).to include('success' => false)
      end

      next unless config[:live]

      it 'answers 504 when the page fetch times out' do
        allow(Html2rss).to receive(:capture).and_raise(Html2rss::RequestService::RequestTimedOut)
        customize_post(path, payload)

        expect(last_response.status).to eq(504)
      end
    end
  end
end
