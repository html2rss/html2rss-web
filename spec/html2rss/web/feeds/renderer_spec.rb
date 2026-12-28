# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::Renderer do
  let(:mock_feed_result) do
    instance_double(
      Html2rss::FeedResult,
      status: nil,
      to_rss: instance_double(RSS::Rss, to_s: '<rss-serialized/>')
    )
  end
  let(:ok_payload) do
    Html2rss::Web::Feeds::Contracts::RenderPayload.new(
      feed: mock_feed_result,
      site_title: 'Test Title',
      url: 'https://example.com'
    )
  end
  let(:empty_payload) do
    Html2rss::Web::Feeds::Contracts::RenderPayload.new(
      feed: nil,
      site_title: 'Test Title',
      url: 'https://example.com'
    )
  end

  before do
    allow(mock_feed_result).to receive(:to_json_feed).and_return(
      {
        version: 'https://jsonfeed.org/version/1.1',
        title: 'Test Title',
        home_page_url: 'https://example.com',
        description: 'Test Desc',
        items: [{ id: '1', url: 'https://example.com/1', title: 'Item 1', content_text: 'Item Description' }]
      }
    )
  end

  def rack_request(path:, accept: nil)
    env = Rack::MockRequest.env_for(path, 'HTTP_HOST' => 'example.test')
    env['HTTP_ACCEPT'] = accept if accept
    Rack::Request.new(env)
  end

  def ok_result
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: ok_payload,
      ttl_seconds: 300,
      cache_key: 'key',
      error_message: nil,
      empty_reason: nil
    )
  end

  def empty_result
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :empty,
      payload: empty_payload,
      ttl_seconds: 300,
      cache_key: 'key',
      decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
      error_message: 'empty page',
      empty_reason: 'content_extraction_empty'
    )
  end

  def error_result(**attrs)
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :error,
      payload: nil,
      ttl_seconds: 0,
      cache_key: 'key',
      decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
      **attrs
    )
  end

  def render_body(result, path:, accept: nil)
    request = rack_request(path: path, accept: accept)
    response = Rack::Response.new
    described_class.render(result, response: response, request: request)
  end

  # rubocop:disable RSpec/ExampleLength
  describe '.render' do
    let(:request) { rack_request(path: '/api/v1/feeds/token.xml') }
    let(:response) { instance_double(Rack::Response, :[]= => nil, :status= => nil) }

    it 'renders RSS via FeedResult#to_rss for .xml paths' do
      expect(render_body(ok_result, path: '/api/v1/feeds/token.xml')).to eq('<rss-serialized/>')
    end

    it 'renders JSON Feed via FeedResult#to_json_feed for .json paths', :aggregate_failures do
      json = JSON.parse(render_body(ok_result, path: '/api/v1/feeds/token.json'))

      expect(json['version']).to eq('https://jsonfeed.org/version/1.1')
      expect(json['title']).to eq('Test Title')
      expect(json['items'].first['id']).to eq('1')
      expect(mock_feed_result).to have_received(:to_json_feed).with(
        feed_url: 'http://example.test/api/v1/feeds/token.json'
      )
    end

    it 'renders the Decision message for empty results' do
      body = render_body(empty_result, path: '/api/v1/feeds/token.xml')

      expect(body).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    end

    it 'sets status, content-type, link alternates, vary, and cache control on the response', :aggregate_failures do
      real_response = Rack::Response.new
      described_class.render(ok_result, response: real_response, request: request)

      expect(real_response.status).to eq(200)
      expect(real_response['Content-Type']).to eq('application/xml')
      expect(real_response['Link']).to eq(
        '</api/v1/feeds/token.xml>; rel="alternate"; type="application/rss+xml", ' \
        '</api/v1/feeds/token.json>; rel="alternate"; type="application/feed+json"'
      )
      expect(real_response['Vary']).to eq('Accept, Host')
      expect(real_response['Cache-Control']).to eq('max-age=300,public')
      expect(real_response['Expires']).to be_a(String)
    end

    it 'publishes Cache-Control for cacheable empty results', :aggregate_failures do
      real_response = Rack::Response.new
      described_class.render(empty_result, response: real_response, request: request)

      expect(real_response.status).to eq(422)
      expect(real_response['Cache-Control']).to eq('max-age=300,public')
    end

    it 'sets no-store when the Decision is not cacheable', :aggregate_failures do
      real_response = Rack::Response.new
      uncacheable = empty_result.with(decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
      described_class.render(uncacheable, response: real_response, request: request)

      expect(real_response.status).to eq(422)
      expect(real_response['Cache-Control']).to include('no-store')
    end

    it 'omits reverse-proxy Docker DNS Hosts from Link targets' do
      env = Rack::MockRequest.env_for('/api/v1/feeds/token.xml', 'HTTP_HOST' => 'html2rss-web-app-1:4000')
      proxied_response = Rack::Response.new

      described_class.render(ok_result, response: proxied_response, request: Rack::Request.new(env))

      expect(proxied_response['Link']).not_to include('html2rss-web-app-1')
    end

    it 'prefers json feed from Accept when path has no format suffix' do
      body = render_body(ok_result, path: '/api/v1/feeds/token', accept: 'application/feed+json;q=0.8, */*;q=0.2')

      expect(JSON.parse(body)['version']).to eq('https://jsonfeed.org/version/1.1')
    end

    it 'falls back to rss when json feed is refused by Accept' do
      body = render_body(
        ok_result,
        path: '/api/v1/feeds/token',
        accept: 'application/feed+json;q=0, application/xml;q=0.4'
      )

      expect(body).to eq('<rss-serialized/>')
    end

    it 'sets diagnostic headers when telemetry is available in feed status', :aggregate_failures do
      status_double = instance_double(
        Html2rss::Status,
        selected_strategy: :default,
        strategy_attempts: [
          { strategy: :default, items_count: 5,
            transport_meta: { 'render_ms' => 120, 'request_id' => 'req-abc.0a1b2c3d' } }
        ]
      )
      allow(mock_feed_result).to receive(:status).and_return(status_double)
      allow(Html2rss::Web::RequestContext).to receive(:request_id).and_return('req-abc')
      resp = Rack::Response.new
      described_class.render(ok_result, response: resp, request: request)

      expect(resp['X-Html2rss-Strategy']).to eq('default')
      expect(resp['X-Html2rss-Render-Ms']).to eq('120')
      expect(resp['X-Html2rss-Request-Id']).to eq('req-abc.0a1b2c3d')
    end

    it 'returns json feed when rss is refused by Accept' do
      body = render_body(
        ok_result,
        path: '/api/v1/feeds/token',
        accept: 'application/xml;q=0, application/feed+json;q=0.4'
      )

      expect(JSON.parse(body)['version']).to eq('https://jsonfeed.org/version/1.1')
    end

    it 'labels JSON Feed responses with the JSON Feed content type' do
      response = Rack::Response.new
      described_class.render(ok_result, response:, request: rack_request(path: '/feed.json'))

      expect(response['Content-Type']).to eq('application/feed+json')
    end

    it 'renders plain-text, accept-only varying envelopes for empty and error results', :aggregate_failures do
      [empty_result, error_result].each do |result|
        response = Rack::Response.new
        described_class.render(result, response:, request:)

        expect(response['Content-Type']).to eq('text/plain; charset=utf-8')
        expect(response['Vary']).to eq('Accept')
        expect(response['Link']).to be_nil
      end
    end

    it 'renders the failure prefix and client message for error results', :aggregate_failures do
      response = Rack::Response.new
      body = described_class.render(error_result, response:, request:)

      expect(body).to eq('Failed to generate feed: Internal Server Error')
      expect(response.status).to eq(500)
    end

    it 'strips control characters and surrounding whitespace from empty-result bodies' do
      decision = Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.with(message: " bad\x00\x01 msg\x0B\x1F ")

      expect(render_body(empty_result.with(decision:), path: '/feed.xml')).to eq('bad msg')
    end

    it 'omits diagnostic headers when no telemetry exists', :aggregate_failures do
      [ok_result, empty_result, error_result].each do |result|
        response = Rack::Response.new
        described_class.render(result, response:, request:)

        expect(response.headers.keys.grep(/X-Html2rss/)).to be_empty
      end
    end

    it 'falls back to result diagnostics when the feed has no status', :aggregate_failures do
      allow(mock_feed_result).to receive(:status).and_return(nil)
      allow(Html2rss::Web::RequestContext).to receive(:request_id).and_return('rid-1')
      diagnostics = Html2rss::Web::ErrorClassifier::Diagnostics.new(render_ms: 0, request_id: 'rid-1.0a1b2c3d')
      response = Rack::Response.new
      described_class.render(ok_result.with(diagnostics:), response:, request:)

      expect(response['X-Html2rss-Render-Ms']).to eq('0')
      expect(response['X-Html2rss-Request-Id']).to eq('rid-1.0a1b2c3d')
      expect(response['X-Html2rss-Strategy']).to be_nil
    end

    it 'omits a scraper request ID that another request\'s scrape sent', :aggregate_failures do
      allow(mock_feed_result).to receive(:status).and_return(nil)
      diagnostics = Html2rss::Web::ErrorClassifier::Diagnostics.new(request_id: 'rid-1.0a1b2c3d')
      [nil, 'rid', 'rid-1.0a1b2c3d', 'rid-1.0', 'other'].each do |own|
        allow(Html2rss::Web::RequestContext).to receive(:request_id).and_return(own)
        response = Rack::Response.new
        described_class.render(ok_result.with(diagnostics:), response:, request:)

        expect(response['X-Html2rss-Request-Id']).to be_nil
      end
    end

    it 'omits the scraper request ID for a dotted ID that only shares the prefix or a cached result',
       :aggregate_failures do
      allow(mock_feed_result).to receive(:status).and_return(nil)
      allow(Html2rss::Web::RequestContext).to receive(:request_id).and_return('rid-1')
      dotted = Html2rss::Web::ErrorClassifier::Diagnostics.new(request_id: 'rid-1.x.0a1b2c3d')
      own = Html2rss::Web::ErrorClassifier::Diagnostics.new(request_id: 'rid-1.0a1b2c3d')
      [ok_result.with(diagnostics: dotted), ok_result.with(diagnostics: own, cache_status: :hit),
       ok_result.with(diagnostics: own, cache_status: :stale)].each do |result|
        response = Rack::Response.new
        described_class.render(result, response:, request:)

        expect(response['X-Html2rss-Request-Id']).to be_nil
      end
    end
  end

  describe '.render (validators and stale copies)' do
    let(:etag) { %("#{Digest::SHA256.hexdigest('<rss-serialized/>')}") }

    def conditional_render(result, if_none_match: nil)
      request = rack_request(path: '/api/v1/feeds/token.xml')
      request.set_header('HTTP_IF_NONE_MATCH', if_none_match) if if_none_match
      response = Rack::Response.new
      [described_class.render(result, response:, request:), response]
    end

    it 'tags a feed body with a strong ETag of its bytes', :aggregate_failures do
      body, response = conditional_render(ok_result)

      expect(body).to eq('<rss-serialized/>')
      expect(response.status).to eq(200)
      expect(response['ETag']).to eq(etag)
    end

    it 'answers a matching If-None-Match with a bodiless 304 that keeps the 200 headers', :aggregate_failures do
      _, fresh = conditional_render(ok_result)
      ["W/\"other\", #{etag}", "W/#{etag}", '*'].each do |if_none_match|
        body, response = conditional_render(ok_result, if_none_match:)

        expect([body, response.status]).to eq(['', 304]), if_none_match
        expect(response['ETag']).to eq(etag)
        expect(response['Cache-Control']).to eq(fresh['Cache-Control'])
      end
    end

    it 'serves the full body when If-None-Match does not match', :aggregate_failures do
      body, response = conditional_render(ok_result, if_none_match: '"other"')

      expect([body, response.status]).to eq(['<rss-serialized/>', 200])
    end

    it 'gives error and empty responses no ETag, even for If-None-Match *', :aggregate_failures do
      [empty_result, error_result].each do |result|
        body, response = conditional_render(result, if_none_match: '*')

        expect(response['ETag']).to be_nil
        expect(response.status).to eq(result.http_status)
        expect(body).not_to be_empty
      end
    end

    it 'marks a stale copy and tells caches to revalidate it', :aggregate_failures do
      _, response = conditional_render(ok_result.with(cache_status: :stale))

      expect(response['X-Html2rss-Stale']).to eq('true')
      expect(response['Cache-Control']).to eq('max-age=0,must-revalidate')
      expect(response['Expires']).to eq('0')
      expect(response['ETag']).to eq(etag)
    end

    it 'does not mark fresh copies as stale' do
      _, response = conditional_render(ok_result.with(cache_status: :hit))

      expect(response['X-Html2rss-Stale']).to be_nil
    end
  end

  describe '.render_error' do
    let(:response) { Rack::Response.new }

    it 'sets plain text content-type and disables cache on the response', :aggregate_failures do
      body = described_class.render_error('Test Error', response: response)

      expect(body).to eq('Failed to generate feed: Test Error')
      expect(response['Content-Type']).to eq('text/plain; charset=utf-8')
      expect(response['Cache-Control']).to eq('private,max-age=0,no-cache,no-store,must-revalidate')
      expect(response['Expires']).to eq('0')
    end

    it 'strips control characters from the message' do
      expect(described_class.render_error("\x00bad\x01 msg\x1F ", response:)).to eq('Failed to generate feed: bad msg')
    end
  end

  describe '.vary (private)' do
    let(:response) { Rack::Response.new }

    it 'sets the fields when no Vary header exists' do
      described_class.send(:vary, response, 'Accept', 'Host')

      expect(response['Vary']).to eq('Accept, Host')
    end

    it 'merges with and deduplicates an existing Vary header', :aggregate_failures do
      response['Vary'] = ' Origin ,Accept,, '
      described_class.send(:vary, response, 'Accept', 'Host')

      expect(response['Vary']).to eq('Origin, Accept, Host')
    end
  end

  describe '.expires (private)' do
    let(:response) { Rack::Response.new }
    let(:now) { Time.utc(2026, 8, 29, 12) }

    before { allow(Time).to receive(:now).and_return(now) }

    it 'sets Expires and max-age relative to now', :aggregate_failures do
      described_class.send(:expires, response, 1)

      expect(response['Expires']).to eq((now + 1).httpdate)
      expect(response['Cache-Control']).to eq('max-age=1')
    end

    it 'appends the cache-control directive when given' do
      described_class.send(:expires, response, 300, cache_control: 'public')

      expect(response['Cache-Control']).to eq('max-age=300,public')
    end

    it 'disables caching for zero or negative lifetimes', :aggregate_failures do
      [0, -1].each do |seconds|
        response = Rack::Response.new
        described_class.send(:expires, response, seconds, cache_control: 'public')

        expect(response['Expires']).to eq('0')
        expect(response['Cache-Control']).to eq('private,max-age=0,no-cache,no-store,must-revalidate')
      end
    end
  end

  describe '.plain_response? (private)' do
    it 'is true for empty and error results only', :aggregate_failures do
      expect(described_class.send(:plain_response?, empty_result)).to be(true)
      expect(described_class.send(:plain_response?, error_result)).to be(true)
      expect(described_class.send(:plain_response?, ok_result)).to be(false)
    end
  end

  describe '.set_header_if_present (private)' do
    let(:response) { Rack::Response.new }

    it 'writes stringified values, including zero', :aggregate_failures do
      described_class.send(:set_header_if_present, response, 'X-A', 0)
      described_class.send(:set_header_if_present, response, 'X-B', 'v')

      expect(response['X-A']).to eq('0')
      expect(response['X-B']).to eq('v')
    end

    it 'skips nil values' do
      described_class.send(:set_header_if_present, response, 'X-A', nil)

      expect(response.headers).not_to have_key('X-A')
    end
  end

  describe '.apply_strategy_header (private)' do
    let(:response) { Rack::Response.new }

    it 'writes the selected strategy', :aggregate_failures do
      status = instance_double(Html2rss::Status, selected_strategy: :faraday)
      described_class.send(:apply_strategy_header, response, status)

      expect(response['X-Html2rss-Strategy']).to eq('faraday')
    end

    it 'skips a missing status or strategy', :aggregate_failures do
      described_class.send(:apply_strategy_header, response, nil)
      described_class.send(:apply_strategy_header, response, instance_double(Html2rss::Status, selected_strategy: nil))

      expect(response.headers).not_to have_key('X-Html2rss-Strategy')
    end
  end

  describe '.plain_text_body (private)' do
    it 'removes control characters except tab and newline, then trims', :aggregate_failures do
      expect(described_class.send(:plain_text_body, " \x00a\x01b\x08\x0B\x0C\x0E\x1Fc\td\n ")).to eq("abc\td")
      expect(described_class.send(:plain_text_body, nil)).to eq('')
    end
  end
  # rubocop:enable RSpec/ExampleLength
end
