# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe Html2rss::Web::AppLogger do
  let(:io) { StringIO.new }

  describe '.logger' do
    it 'writes one JSON line', :aggregate_failures do
      allow(Logger).to receive(:new).and_wrap_original do |method, _device, *rest|
        method.call(io, *rest)
      end
      described_class.reset_logger!
      described_class.logger.info({ event_name: 'boot.test', component: 'boot' }.to_json)

      payload = JSON.parse(io.string)
      expect(payload).to include(
        'event_name' => 'boot.test',
        'component' => 'boot',
        'service' => 'html2rss-web'
      )
      expect(io.string.lines.size).to eq(1)
    end

    it 'enables $stdout.sync so Falcon workers flush JSON lines immediately' do
      $stdout.sync = false
      described_class.reset_logger!

      described_class.logger

      expect($stdout.sync).to be(true)
    ensure
      described_class.reset_logger!
    end

    it 'shares the logger instance across different fibers' do
      described_class.reset_logger!
      logger_a = Fiber.new { described_class.logger }.resume
      logger_b = Fiber.new { described_class.logger }.resume

      expect(logger_a).to be(logger_b)
    end

    it 'formats gem log lines as JSON with sanitized message text', :aggregate_failures do
      set_gem_request_context
      Logger.new(io).tap { it.formatter = described_class.gem_formatter }
            .warn('no scraper matched https://x.test/a?token=1 (tried faraday)')
      payload = JSON.parse(io.string)

      expect(payload).to include('level' => 'WARN', 'request_id' => 'req-gem', 'component' => 'html2rss')
      expect(payload['message']).to include('x.test')
      expect(payload['message']).not_to include('token=1')
      expect(payload).not_to have_key('tried')
      expect(payload).not_to have_key('event_name')
    ensure
      Html2rss::Web::RequestContext.clear!
    end

    # rubocop:disable-next RSpec/ExampleLength -- event_name promotion + message sanitize assert
    it 'promotes gem JSON event_name and structured fields', :aggregate_failures do
      set_gem_request_context
      gem_body = {
        event_name: 'auto_source.no_scraper', host: 'x.test', category: 'app_shell',
        message: 'no scraper matched https://x.test/a?token=1 (app-shell)'
      }.to_json
      Logger.new(io).tap { it.formatter = described_class.gem_formatter }.warn(gem_body)
      payload = JSON.parse(io.string)

      expect(payload).to include(
        'event_name' => 'auto_source.no_scraper', 'host' => 'x.test', 'category' => 'app_shell',
        'component' => 'html2rss', 'request_id' => 'req-gem'
      )
      expect(payload['message']).to include('x.test')
      expect(payload['message']).not_to include('token=1')
    ensure
      Html2rss::Web::RequestContext.clear!
    end
  end

  describe 'gem free-form message' do
    it 'is capped and scrubbed', :aggregate_failures do
      Logger.new(io).tap { it.formatter = described_class.gem_formatter }.warn("oops \xFF #{'m' * 5_000}".b)
      message = JSON.parse(io.string)['message']

      expect(message.length).to eq(Html2rss::Web::LogSanitizer::MESSAGE_LIMIT)
      expect(message).to start_with('oops ?')
    end
  end

  describe '.format_entry' do
    it 'renders base fields and the message hash as one newline-terminated JSON line', :aggregate_failures do
      line = described_class.send(:format_entry, 'WARN', Time.utc(2026, 3, 21, 1, 2, 3), 'ignored', { a: 1 })

      expect(line).to end_with("}\n")
      expect(JSON.parse(line)).to eq(
        'timestamp' => '2026-03-21T01:02:03Z', 'level' => 'WARN', 'service' => 'html2rss-web', 'a' => 1
      )
    end

    it 'wraps plain text under message' do
      line = described_class.send(:format_entry, 'INFO', Time.utc(2026, 3, 21), nil, 'hello')

      expect(JSON.parse(line)).to include('message' => 'hello')
    end
  end

  describe '.base_payload' do
    it 'carries timestamp, level and service' do
      payload = described_class.send(:base_payload, 'ERROR', Time.utc(2026, 3, 21, 4, 5, 6))

      expect(payload).to eq(timestamp: '2026-03-21T04:05:06Z', level: 'ERROR', service: 'html2rss-web')
    end
  end

  describe '.normalize_message' do
    it 'passes hashes through unchanged' do
      hash = { a: 1 }

      expect(described_class.send(:normalize_message, hash)).to be(hash)
    end

    it 'passes hash subclasses through unchanged' do
      subclass = Class.new(Hash)
      hash = subclass[:a, 1]

      expect(described_class.send(:normalize_message, hash)).to be(hash)
    end

    it 'parses JSON object lines' do
      expect(described_class.send(:normalize_message, '{"event_name":"x","n":1}')).to eq(event_name: 'x', n: 1)
    end

    it 'stringifies non-string messages under message' do
      expect(described_class.send(:normalize_message, :plain)).to eq(message: 'plain')
    end

    ['plain text', '[1,2]', '{not json', '"str"'].each do |text|
      it "wraps #{text.inspect} under message" do
        expect(described_class.send(:normalize_message, text)).to eq(message: text)
      end
    end
  end

  describe '.parsed_json' do
    it 'parses objects with symbol keys, ignoring leading whitespace' do
      expect(described_class.send(:parsed_json, " \n{\"a\":{\"b\":1}}")).to eq(a: { b: 1 })
    end

    ['', 'text', '[1]', ' [{"a":1}]'].each do |text|
      it "does not attempt to parse #{text.inspect}" do
        allow(JSON).to receive(:parse).and_call_original

        described_class.send(:parsed_json, text)

        expect(JSON).not_to have_received(:parse)
      end
    end

    ['', 'text', '[1]', '{bad', '{"a":1} trailing'].each do |text|
      it "is nil for #{text.inspect}" do
        expect(described_class.send(:parsed_json, text)).to be_nil
      end
    end
  end

  describe '.gem_structured_payload' do
    it 'symbolizes hash keys when event_name is present' do
      expect(described_class.send(:gem_structured_payload, { 'event_name' => 'x', 'a' => 1 }))
        .to eq(event_name: 'x', a: 1)
    end

    it 'parses JSON strings carrying an event_name' do
      expect(described_class.send(:gem_structured_payload, '{"event_name":"x"}')).to eq(event_name: 'x')
    end

    it 'accepts hash subclasses' do
      subclass = Class.new(Hash)
      msg = subclass[:event_name, 'x']

      expect(described_class.send(:gem_structured_payload, msg)).to eq(event_name: 'x')
    end

    [{ a: 1 }, '{"a":1}', 'text', '[1]', nil].each do |msg|
      it "is nil without an event_name (#{msg.inspect})" do
        expect(described_class.send(:gem_structured_payload, msg)).to be_nil
      end
    end
  end

  describe '.gem_body' do
    it 'stringifies non-string free-form messages' do
      expect(described_class.send(:gem_body, :plain)).to eq(message: 'plain')
    end

    it 'sanitizes structured payloads' do
      body = described_class.send(:gem_body, { event_name: 'x', message: 'see https://x.test/a?token=1' })

      expect(body).to include(event_name: 'x')
      expect(body[:message]).not_to include('token=1')
    end

    it 'sanitizes free-form text under message' do
      body = described_class.send(:gem_body, 'see https://x.test/a?token=1')

      expect(body.keys).to eq([:message])
      expect(body[:message]).to match(%r{\Asee https://x\.test/\[\h+\]\z})
    end
  end

  describe '.build_logger' do
    it 'turns on sync for the stdout device' do
      allow($stdout).to receive(:sync=)

      described_class.send(:build_logger)

      expect($stdout).to have_received(:sync=).with(true)
    end

    it 'writes JSON lines to the current $stdout' do
      expect { described_class.send(:build_logger).info('hi') }
        .to output(a_string_including('"message":"hi"', '"level":"INFO"')).to_stdout
    end
  end

  describe '.sanitize_gem_structured' do
    it 'sanitizes sensitive detail fields' do
      result = described_class.send(:sanitize_gem_structured, { event_name: 'x', path: '/api/v1/feeds/abc123.xml' })

      expect(result).to eq(event_name: 'x', path: '/api/v1/feeds/[REDACTED].xml')
    end

    it 'sanitizes string messages' do
      result = described_class.send(:sanitize_gem_structured, { event_name: 'x', message: 'https://x.test/a?token=1' })

      expect(result[:message]).to match(%r{\Ahttps://x\.test/\[\h+\]\z})
    end

    it 'leaves non-string messages as sanitized details', :aggregate_failures do
      allow(Html2rss::Web::LogSanitizer).to receive(:sanitize_text).and_call_original

      result = described_class.send(:sanitize_gem_structured, { event_name: 'x', message: 5 })

      expect(result).to eq(event_name: 'x', message: 5)
      expect(Html2rss::Web::LogSanitizer).not_to have_received(:sanitize_text)
    end
  end

  describe '.gem_formatter' do
    it 'emits base fields, component and request context for structured gem payloads', :aggregate_failures do
      set_gem_request_context
      line = described_class.gem_formatter.call('WARN', Time.utc(2026, 3, 21, 1, 2, 3), 'prog', { event_name: 'x' })

      expect(JSON.parse(line)).to include(
        'timestamp' => '2026-03-21T01:02:03Z', 'level' => 'WARN', 'service' => 'html2rss-web',
        'component' => 'html2rss', 'request_id' => 'req-gem', 'event_name' => 'x'
      )
    ensure
      Html2rss::Web::RequestContext.clear!
    end
  end

  describe '.reset_logger!' do
    it 'forces a new logger to be built' do
      first = described_class.logger
      described_class.reset_logger!

      expect(described_class.logger).not_to be(first)
    ensure
      described_class.reset_logger!
    end
  end

  def set_gem_request_context
    Html2rss::Web::RequestContext.set!(
      Html2rss::Web::RequestContext::Context.new(
        request_id: 'req-gem', path: '/api/v1/feeds/[REDACTED]', http_method: 'GET',
        route_group: 'feed_render', actor: nil, strategy: nil,
        started_at: '2026-03-21T00:00:00Z',
        monotonic_start: Process.clock_gettime(Process::CLOCK_MONOTONIC)
      )
    )
  end
end
