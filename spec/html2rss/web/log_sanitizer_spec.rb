# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe Html2rss::Web::LogSanitizer do
  let(:io) { StringIO.new }
  let(:expected_news_url) do
    {
      host: 'news.ycombinator.com',
      scheme: 'https',
      hash: Digest::SHA256.hexdigest('https://news.ycombinator.com')[0..11]
    }
  end
  let(:context) do
    Html2rss::Web::RequestContext::Context.new(
      request_id: 'req-123',
      path: '/api/v1/feeds/[REDACTED]',
      http_method: 'GET',
      route_group: 'api_v1',
      actor: nil,
      strategy: 'default',
      started_at: '2026-03-21T00:00:00Z',
      monotonic_start: Process.clock_gettime(Process::CLOCK_MONOTONIC)
    )
  end

  before do
    Html2rss::Web::RequestContext.set!(context)
    Html2rss::Web::AppLogger.reset_logger!
    allow(Logger).to receive(:new).and_wrap_original do |method, _device, *rest|
      method.call(io, *rest)
    end
  end

  after do
    Html2rss::Web::RequestContext.clear!
  end

  it 'redacts feed tokens from token feed request paths', :aggregate_failures do
    expect(described_class.sanitize_path('/api/v1/feeds/token-value-123')).to eq('/api/v1/feeds/[REDACTED]')
    expect(described_class.sanitize_path('/api/v1/feeds/token-value-123.json')).to eq('/api/v1/feeds/[REDACTED].json')
    expect(
      described_class.sanitize_path('/api/v1/feeds/eyJwIjoiYS5iLmMifQ==.xml')
    ).to eq('/api/v1/feeds/[REDACTED].xml')
  end

  it 'keeps Customize action paths readable' do
    paths = Html2rss::Web::Routes::ApiV1::FeedRoutes::CUSTOMIZE_HANDLERS.keys.map { "/api/v1/feeds/#{it}" }

    expect(paths.map { described_class.sanitize_path(it) }).to eq(paths)
  end

  it 'leaves non-feed paths unchanged when they use supported suffixes', :aggregate_failures do
    expect(described_class.sanitize_path('/api/v1/health.json')).to eq('/api/v1/health.json')
    expect(described_class.sanitize_path('/api/v1/status.xml')).to eq('/api/v1/status.xml')
    expect(described_class.sanitize_path('/feeds/public.rss')).to eq('/feeds/public.rss')
  end

  it 'replaces logged urls with hashed host metadata' do
    expect(described_class.sanitize_details(url: 'https://news.ycombinator.com')).to eq(url: expected_news_url)
  end

  it 'redacts urls inside error_message text and truncates to 200 chars', :aggregate_failures do
    long_suffix = 'x' * 180
    raw_url = 'https://news.ycombinator.com/item?token=secret'
    message = "failed fetching #{raw_url} #{long_suffix}"
    sanitized = described_class.sanitize_details(error_message: message)[:error_message]
    redacted = "https://news.ycombinator.com/[#{url_hash(raw_url)}]"

    expect(sanitized).to include(redacted)
    expect(sanitized).not_to include('token=secret')
    expect(sanitized.length).to eq(200)
  end

  it 'bounds long paths and feed names and marks the cut', :aggregate_failures do
    long = "/#{'a' * 8_000}"
    sanitized = described_class.sanitize_details(path: long, feed_name: long)

    expect(sanitized.values.map(&:length)).to all(eq(300 + '...[truncated]'.length))
    expect(sanitized.values).to all(end_with('...[truncated]'))
  end

  it 'keeps the feed.render and request.error log lines bounded for an 8,000-character path', :aggregate_failures do
    long = "/#{'a' * 8_000}"
    Html2rss::Web::Observability.emit(event_name: 'feed.render', outcome: 'failure', level: :warn,
                                      details: { path: long, feed_name: long })
    Html2rss::Web::Observability.emit(event_name: 'request.error', outcome: 'failure', level: :warn,
                                      details: { path: long })

    expect(io.string.lines.map(&:length)).to all(be < 1_000)
    expect(io.string.scan('...[truncated]').length).to eq(3)
  end

  it 'redacts a feed token and everything after it', :aggregate_failures do
    token = 'eyJwIjoiYS5iLmMifQ'

    ["/#{token}/x", "/#{token}/", "/#{token}.json/x", "/#{token}.json/"].each do |suffix|
      sanitized = described_class.sanitize_path("/api/v1/feeds#{suffix}")

      expect(sanitized).to eq('/api/v1/feeds/[REDACTED]')
    end
  end

  it 'redacts a feed token behind repeated slashes or another letter case', :aggregate_failures do
    ['//api/v1/feeds/tok', '/api//v1//feeds//tok', '/API/v1/Feeds/tok', '///Api/V1/feeds/tok/x'].each do |path|
      expect(described_class.sanitize_path(path)).to eq('/api/v1/feeds/[REDACTED]')
    end
    expect(described_class.sanitize_path('//API/v1/feeds/tok.json')).to eq('/api/v1/feeds/[REDACTED].json')
  end

  it 'redacts a token route in a feed name and keeps real names', :aggregate_failures do
    ['//api/v1/feeds/tok', '/API/v1/feeds/tok', 'api/v1/feeds/tok'].each do |name|
      expect(described_class.sanitize_details(feed_name: name)).to eq(feed_name: '/api/v1/feeds/[REDACTED]')
    end
    ['example', 'apple.com/newsroom.rss', 'a/b/c'].each do |name|
      expect(described_class.sanitize_details(feed_name: name)).to eq(feed_name: name)
    end
  end

  it 'bounds client-controlled request fields', :aggregate_failures do
    long = 'z' * 5_000
    sanitized = described_class.sanitize_details(
      strategy: long, user_agent: long, reason: long, request_id: long, details: { user_agent: long }
    )

    expect(sanitized.values_at(:strategy, :user_agent, :reason, :request_id)).to all(end_with('...[truncated]'))
    expect(sanitized[:details][:user_agent]).to end_with('...[truncated]')
    expect(sanitized.to_json.length).to be < 2_000
  end

  it 'caps free-form text and scrubs invalid bytes', :aggregate_failures do
    text = described_class.sanitize_text("bad \xFF\xFE #{'m' * 5_000}".b, limit: described_class::MESSAGE_LIMIT)

    expect(text.length).to eq(described_class::MESSAGE_LIMIT)
    expect(text).to start_with('bad ??')
    expect(text).to be_valid_encoding
  end

  it 'scrubs invalid and binary bytes from paths', :aggregate_failures do
    ["/\xFF\xFEab", "/api/v1/feeds/\xFF/x".b, "/ab\xC3".dup.force_encoding('UTF-8')].each do |path|
      sanitized = described_class.sanitize_path(path)

      expect(sanitized).to be_valid_encoding
      expect { sanitized.to_json }.not_to raise_error
    end
  end

  it 'keeps paths and feed names within the limit whole', :aggregate_failures do
    name = "#{'a' * 255}.json"

    expect(described_class.sanitize_path("/#{name}")).to eq("/#{name}")
    expect(described_class.sanitize_details(feed_name: name)).to eq(feed_name: name)
  end

  it 'falls back to a hash for malformed urls' do
    expect(described_class.sanitize_details(url: '://bad url')).to eq(
      url: { hash: Digest::SHA256.hexdigest('://bad url')[0..11] }
    )
  end

  it 'sanitizes nested url fields when emitting shared log events' do
    Html2rss::Web::LogEvent.emit(payload: nested_url_payload)

    payload = JSON.parse(io.string.lines.last, symbolize_names: true)

    expect(payload.slice(:url, :related_urls, :details)).to eq(expected_nested_url_payload)
  end

  it 'sanitizes security logger token usage fields' do
    Html2rss::Web::SecurityLogger.log_token_usage('very-secret-token', 'https://news.ycombinator.com', true)
    payload = JSON.parse(io.string.lines.last, symbolize_names: true)

    expect(payload.slice(:event_name, :path, :details)).to eq(
      event_name: 'token_usage',
      path: '/api/v1/feeds/[REDACTED]',
      details: {
        url: expected_news_url,
        token_hash: Digest::SHA256.hexdigest('very-secret-token')[0..7],
        success: true
      }
    )
  end

  it 'emits event_name for rate limit exceeded' do
    Html2rss::Web::SecurityLogger.log_rate_limit_exceeded('203.0.113.10', '/api/v1/feeds', 60)
    payload = JSON.parse(io.string.lines.last, symbolize_names: true)

    expect(payload[:event_name]).to eq('rate_limit_exceeded')
    expect(payload).not_to have_key(:security_event)
  end

  it 'sanitizes security logger fallback output when structured logging fails' do
    failing_logger = instance_double(Logger)
    allow(failing_logger).to receive(:info).and_raise(JSON::GeneratorError, 'boom')
    allow(Html2rss::Web::AppLogger).to receive(:logger).and_return(failing_logger)
    allow(Kernel).to receive(:warn)
    emit_failing_token_usage_log

    expect(Kernel).to have_received(:warn).with('Structured logging fallback: JSON::GeneratorError: boom')
    expect(fallback_warning_line).to eq(expected_fallback_warning_line)
  end

  it 'sanitizes observability details' do
    Html2rss::Web::Observability.emit(
      event_name: 'feed.render',
      outcome: 'success',
      details: { url: 'https://news.ycombinator.com', strategy: 'default' }
    )

    lines = io.string.lines.map { |line| JSON.parse(line, symbolize_names: true) }
    observability_payload = lines.first

    expect(observability_payload.dig(:details, :url)).to eq(expected_news_url)
  end

  it 'includes non-negative duration_ms for events inside a request' do
    Html2rss::Web::Observability.emit(event_name: 'boot.test', outcome: 'success', details: {})

    payload = JSON.parse(io.string.lines.last, symbolize_names: true)
    expect(payload[:duration_ms]).to be_a(Integer).and be >= 0
  end

  it 'omits duration_ms outside a request' do
    Html2rss::Web::RequestContext.clear!
    Html2rss::Web::Observability.emit(event_name: 'boot.test', outcome: 'success', details: {})

    payload = JSON.parse(io.string.lines.last, symbolize_names: true)
    expect(payload).not_to have_key(:duration_ms)
  end

  it 'returns nil for a nil path and stringifies other path inputs', :aggregate_failures do
    expect(described_class.sanitize_path(nil)).to be_nil
    expect(described_class.sanitize_path(:'/api/v1/feeds/tok')).to eq('/api/v1/feeds/[REDACTED]')
  end

  it 'redacts feed tokens only under the feeds route', :aggregate_failures do
    expect(described_class.sanitize_path('/api/v1/feeds/')).to eq('/api/v1/feeds/')
    expect(described_class.sanitize_path('/api/v1/feeds/tok/extra')).to eq('/api/v1/feeds/[REDACTED]')
    expect(described_class.sanitize_path('/api/v1/feeds/tok?x=1')).to eq('/api/v1/feeds/[REDACTED]')
    expect(described_class.sanitize_path('/x/api/v1/feeds/tok')).to eq('/x/api/v1/feeds/tok')
    expect(described_class.sanitize_path('/api/v1/feeds/tok.txt')).to eq('/api/v1/feeds/[REDACTED]')
  end

  it 'sanitizes text without a limit and with non-string input', :aggregate_failures do
    expect(described_class.sanitize_text(nil)).to eq('')
    expect(described_class.sanitize_text(:plain)).to eq('plain')
    expect(described_class.sanitize_text('a' * 300)).to eq('a' * 300)
    expect(described_class.sanitize_text('abcdef', limit: 3)).to eq('abc')
    expect(described_class.sanitize_text('abc', limit: 0)).to eq('')
  end

  it 'redacts http, https and mixed-case urls in text and stops at delimiters', :aggregate_failures do
    expect(described_class.sanitize_text('see http://a.example/x?y=1 now'))
      .to eq("see http://a.example/[#{url_hash('http://a.example/x?y=1')}] now")
    expect(described_class.sanitize_text('"HTTPS://B.example/p"'))
      .to eq("\"https://b.example/[#{url_hash('HTTPS://B.example/p')}]\"")
    expect(described_class.sanitize_text("<'https://c.example/p'>"))
      .to eq("<'https://c.example/[#{url_hash('https://c.example/p')}]'>")
    expect(described_class.sanitize_text('ftp://d.example/p')).to eq('ftp://d.example/p')
    expect(described_class.sanitize_text('https://one.example/a https://two.example/b'))
      .to eq("https://one.example/[#{url_hash('https://one.example/a')}] " \
             "https://two.example/[#{url_hash('https://two.example/b')}]")
  end

  it 'hashes urls without a usable host in text', :aggregate_failures do
    expect(described_class.sanitize_text('x http://[bad y')).to eq("x [#{url_hash('http://[bad')}] y")
    expect(described_class.sanitize_details(url: 'http://')[:url].keys).to eq([:hash])
  end

  it 'sanitizes details recursively without mutating the input', :aggregate_failures do
    details = { 'nested' => { path: '/api/v1/feeds/tok' }, list: [{ url: 'https://a.example' }, 'x'], keep: 1 }
    result = described_class.sanitize_details(details)

    expect(result['nested']).to eq(path: '/api/v1/feeds/[REDACTED]')
    expect(result[:list]).to eq([{ url: expected_sanitized_url('a.example', 'https://a.example') }, 'x'])
    expect(result[:keep]).to eq(1)
    expect(details['nested']).to eq(path: '/api/v1/feeds/tok')
  end

  it 'applies key-based redaction to string and symbol keys of url and path fields', :aggregate_failures do
    result = described_class.sanitize_details(
      'url' => 'https://a.example', feed_url: 'https://b.example', 'feed_urls' => ['https://c.example'],
      'endpoint' => '/api/v1/feeds/tok', path: '/api/v1/feeds/tok.xml'
    )

    expect(result['url']).to eq(expected_sanitized_url('a.example', 'https://a.example'))
    expect(result[:feed_url]).to eq(expected_sanitized_url('b.example', 'https://b.example'))
    expect(result['feed_urls']).to eq([expected_sanitized_url('c.example', 'https://c.example')])
    expect(result['endpoint']).to eq('/api/v1/feeds/[REDACTED]')
    expect(result[:path]).to eq('/api/v1/feeds/[REDACTED].xml')
  end

  it 'leaves look-alike url and path keys untouched' do
    result = described_class.sanitize_details(
      urlish: 'https://d.example', my_url_x: 'https://e.example', mypath: '/api/v1/feeds/tok'
    )

    expect(result).to eq(urlish: 'https://d.example', my_url_x: 'https://e.example', mypath: '/api/v1/feeds/tok')
  end

  it 'keeps empty and nil url values and stringifies other url values', :aggregate_failures do
    expect(described_class.sanitize_details(url: '')).to eq(url: '')
    expect(described_class.sanitize_details(url: nil)).to eq(url: nil)
    expect(described_class.sanitize_details(url: URI('https://a.example'))).to eq(
      url: expected_sanitized_url('a.example', 'https://a.example')
    )
  end

  it 'only truncates and redacts error_message strings', :aggregate_failures do
    long = 'y' * 250
    result = described_class.sanitize_details(
      'error_message' => long, other_message: long, error_message_list: [long],
      nested: { error_message: ["boom #{long}"] }
    )

    expect(result['error_message']).to eq('y' * 200)
    expect(result[:other_message]).to eq(long)
    expect(result[:error_message_list]).to eq([long])
    expect(result[:nested][:error_message]).to eq(["boom #{'y' * 195}"])
    expect(described_class.sanitize_details(error_message: 42)).to eq(error_message: 42)
  end

  it 'hashes the full original url and keeps only scheme and host', :aggregate_failures do
    raw = 'https://a.example:8443/secret?q=1#frag'
    result = described_class.sanitize_details(url: raw)[:url]

    expect(result).to eq(host: 'a.example', scheme: 'https', hash: url_hash(raw))
    expect(result[:hash].length).to eq(12)
    expect(described_class.sanitize_details(url: 'https://user:pw@a.example/')[:url].keys).to eq([:hash])
  end

  private

  # @return [Hash{Symbol=>Object}]
  def nested_url_payload
    {
      url: 'https://news.ycombinator.com',
      related_urls: ['https://example.com/feed.xml'],
      details: { url: 'https://lobste.rs/s/test' }
    }
  end

  # @return [Hash{Symbol=>Object}]
  def expected_nested_url_payload
    {
      url: expected_sanitized_url('news.ycombinator.com', 'https://news.ycombinator.com'),
      related_urls: [
        expected_sanitized_url('example.com', 'https://example.com/feed.xml')
      ],
      details: {
        url: expected_sanitized_url('lobste.rs', 'https://lobste.rs/s/test')
      }
    }
  end

  # @param host [String]
  # @param url [String]
  # @return [Hash{Symbol=>String}]
  def expected_sanitized_url(host, url)
    { host:, scheme: 'https', hash: url_hash(url) }
  end

  # @param url [String]
  # @return [String]
  def url_hash(url)
    Digest::SHA256.hexdigest(url)[0..11]
  end

  # @return [void]
  def emit_failing_token_usage_log
    Html2rss::Web::SecurityLogger.log_token_usage(
      'very-secret-token',
      'https://news.ycombinator.com/private/feed',
      true
    )
  end

  # @return [String]
  def fallback_warning_line
    warning_messages = RSpec::Mocks.space.proxy_for(Kernel).messages_arg_list.map(&:first)
    warning_messages.find { |message| message.include?('payload=') }
  end

  # @return [Hash{Symbol=>String}]
  def sanitized_fallback_url
    expected_sanitized_url('news.ycombinator.com', 'https://news.ycombinator.com/private/feed')
  end

  # @return [String]
  def expected_fallback_warning_line
    'payload={event_name: "token_usage", details: {success: true, ' \
      "url: #{sanitized_fallback_url.inspect}, token_hash: \"01cadf39\"}}"
  end
end
