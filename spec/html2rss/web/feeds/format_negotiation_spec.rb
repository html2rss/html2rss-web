# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::FormatNegotiation do
  def rack_request(path:, accept: nil)
    env = Rack::MockRequest.env_for(path, 'HTTP_HOST' => 'example.test')
    env['HTTP_ACCEPT'] = accept if accept
    Rack::Request.new(env)
  end

  describe '.format_for_request' do
    it 'prefers path extension over Accept', :aggregate_failures do
      json_path = rack_request(path: '/feed.json', accept: 'application/xml')
      xml_path = rack_request(path: '/feed.xml', accept: 'application/feed+json')

      expect(described_class.format_for_request(json_path)).to eq(described_class::JSON_FEED)
      expect(described_class.format_for_request(xml_path)).to eq(described_class::RSS)
    end
  end

  describe '.format_for_request with whitespace before Accept parameters' do
    it 'ignores optional whitespace around the semicolon (RFC 7231)', :aggregate_failures do
      json = rack_request(path: '/feed', accept: 'application/json ; q=0.5')
      rss = rack_request(path: '/feed', accept: 'application/json;q=0.2 , application/xml ; q=0.9')

      expect(described_class.format_for_request(json)).to eq(described_class::JSON_FEED)
      expect(described_class.format_for_request(rss)).to eq(described_class::RSS)
    end
  end

  describe '.strip_known_extension' do
    it 'removes known extensions', :aggregate_failures do
      expect(described_class.strip_known_extension('/feed.json')).to eq('/feed')
      expect(described_class.strip_known_extension('/feed.rss')).to eq('/feed')
      expect(described_class.strip_known_extension('/feed')).to eq('/feed')
    end
  end

  describe '.format_for_request (Accept negotiation)' do
    def negotiate(accept, path: '/feed')
      described_class.format_for_request(rack_request(path:, accept:))
    end

    it 'defaults to RSS without an Accept header or path extension', :aggregate_failures do
      expect(negotiate(nil)).to eq(described_class::RSS)
      expect(negotiate('')).to eq(described_class::RSS)
      expect(negotiate('text/html')).to eq(described_class::RSS)
    end

    it 'chooses JSON Feed for JSON media types', :aggregate_failures do
      expect(negotiate('application/feed+json')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json')).to eq(described_class::JSON_FEED)
      expect(negotiate('APPLICATION/JSON')).to eq(described_class::JSON_FEED)
      expect(negotiate(' application/json; q=0.5 ')).to eq(described_class::JSON_FEED)
    end

    it 'chooses RSS for RSS media types', :aggregate_failures do
      %w[application/rss+xml application/xml text/xml].each do |type|
        expect(negotiate(type)).to eq(described_class::RSS)
      end
    end

    it 'prefers the higher quality and, on ties, RSS', :aggregate_failures do
      expect(negotiate('application/json;q=0.9, application/xml;q=0.8')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json;q=0.8, application/xml;q=0.9')).to eq(described_class::RSS)
      expect(negotiate('application/json, application/xml')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/xml, application/json')).to eq(described_class::RSS)
      expect(negotiate('application/json;q=0.5, application/xml;q=0.5')).to eq(described_class::JSON_FEED)
    end

    it 'prefers more specific ranges at equal quality', :aggregate_failures do
      expect(negotiate('*/*, application/json')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/*, application/xml')).to eq(described_class::RSS)
      expect(negotiate('*/*')).to eq(described_class::RSS)
      expect(negotiate('application/*')).to eq(described_class::RSS)
    end

    it 'ignores ranges with q=0', :aggregate_failures do
      expect(negotiate('application/json;q=0')).to eq(described_class::RSS)
      expect(negotiate('application/json;q=0, application/xml')).to eq(described_class::RSS)
      expect(negotiate('application/xml;q=0, application/json')).to eq(described_class::JSON_FEED)
    end

    it 'clamps and tolerates malformed quality values', :aggregate_failures do
      expect(negotiate('application/json;q=5, application/xml;q=1')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json;q=-1')).to eq(described_class::RSS)
      expect(negotiate('application/json;q=abc, application/xml;q=0.5')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json;charset=utf-8')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json;foo=1;q=0.2, application/xml;q=0.3')).to eq(described_class::RSS)
    end

    it 'skips malformed ranges', :aggregate_failures do
      expect(negotiate('json, /, application/, /json, application/json')).to eq(described_class::JSON_FEED)
      expect(negotiate('json')).to eq(described_class::RSS)
      expect(negotiate(',,')).to eq(described_class::RSS)
    end

    it 'maps path extensions regardless of Accept', :aggregate_failures do
      expect(negotiate('application/json', path: '/f.rss')).to eq(described_class::RSS)
      expect(negotiate('application/json', path: '/f.xml')).to eq(described_class::RSS)
      expect(negotiate(nil, path: '/f.json')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/json', path: '/f.jsonx')).to eq(described_class::JSON_FEED)
      expect(negotiate('application/xml', path: '/f.json.bak')).to eq(described_class::RSS)
    end
  end

  describe '.preferred_media_type' do
    let(:offers) { %w[text/html text/markdown] }

    browser = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8'

    {
      browser => 'text/html',
      '*/*' => 'text/html',
      nil => 'text/html',
      '' => 'text/html',
      'text/markdown' => 'text/markdown',
      'TEXT/MARKDOWN' => 'text/markdown',
      'text/markdown, text/html' => 'text/markdown',
      'text/html, text/markdown' => 'text/html',
      'text/markdown;q=0.9, text/html' => 'text/html',
      'text/markdown, text/html;q=0.9' => 'text/markdown',
      'text/*, text/markdown' => 'text/markdown',
      'text/html;q=0, */*' => 'text/markdown',
      '*/*, text/html;q=0' => 'text/markdown',
      'text/html;q=0.1, */*;q=0.9' => 'text/markdown',
      'text/markdown;q=0, */*' => 'text/html',
      'text/*;q=0, text/markdown' => 'text/markdown',
      'text/html;q=0' => 'text/html',
      'text/markdown;q=0' => 'text/html',
      'application/json' => 'text/html'
    }.each do |accept, expected|
      it "picks #{expected} for Accept #{accept.inspect}" do
        expect(described_class.preferred_media_type(rack_request(path: '/', accept:), offers)).to eq(expected)
      end
    end
  end

  describe '.request_path' do
    it 'returns PATH_INFO as a string', :aggregate_failures do
      expect(described_class.request_path(rack_request(path: '/a/b.json'))).to eq('/a/b.json')
      expect(described_class.request_path(Rack::Request.new({}))).to eq('')
    end
  end

  describe '.content_type' do
    it 'maps formats to HTTP content types', :aggregate_failures do
      expect(described_class.content_type(described_class::JSON_FEED)).to eq('application/feed+json')
      expect(described_class.content_type(described_class::RSS)).to eq('application/xml')
    end
  end

  describe '.strip_known_extension (edges)' do
    it 'strips only a trailing known suffix, once', :aggregate_failures do
      expect(described_class.strip_known_extension('feed.xml')).to eq('feed')
      expect(described_class.strip_known_extension('feed.json.rss')).to eq('feed.json')
      expect(described_class.strip_known_extension('feed.json.bak')).to eq('feed.json.bak')
      expect(described_class.strip_known_extension(nil)).to eq('')
      expect(described_class.strip_known_extension(:'a.json')).to eq('a')
    end
  end

  describe '.parse_accept (private)' do
    def media_range(type, subtype, quality, position)
      Html2rss::Web::Feeds::FormatNegotiation::MediaRange.new(type:, subtype:, quality:, position:)
    end

    def parse(header)
      described_class.send(:parse_accept, header)
    end

    it 'normalizes case and whitespace and keeps source positions', :aggregate_failures do
      expect(parse(' Application/JSON ; Q=0.5 , text/xml;q=2,  */*;charset=x;q=0.3 ')).to eq(
        [media_range('application', 'json', 0.5, 0), media_range('text', 'xml', 1.0, 1), media_range('*', '*', 0.3, 2)]
      )
    end

    it 'keeps the position of a range after skipped ones' do
      expect(parse('json, , text/xml')).to eq([media_range('text', 'xml', 1.0, 2)])
    end

    it 'splits type and subtype on the first slash only' do
      expect(parse('a/b/c')).to eq([media_range('a', 'b/c', 1.0, 0)])
    end

    it 'drops ranges lacking a type or subtype', :aggregate_failures do
      expect(parse('application/')).to eq([])
      expect(parse('/json')).to eq([])
      expect(parse('json')).to eq([])
      expect(parse(';q=1')).to eq([])
      expect(parse(',a/b')).to eq([media_range('a', 'b', 1.0, 1)])
      expect(parse(nil)).to eq([])
    end
  end

  describe '.extract_quality (private)' do
    def quality(*parts)
      described_class.send(:extract_quality, parts)
    end

    it 'defaults to 1.0 without a q parameter', :aggregate_failures do
      expect(quality).to eq(1.0)
      expect(quality('charset=utf-8')).to eq(1.0)
    end

    it 'reads the q parameter among others, tolerating whitespace', :aggregate_failures do
      expect(quality('foo=1', ' q=0.3 ', 'bar=2')).to eq(0.3)
      expect(quality(' q=0.25')).to eq(0.25)
      expect(quality('q=0.4', 'foo=1')).to eq(0.4)
    end

    it 'clamps to the 0..1 range', :aggregate_failures do
      expect(quality('q=5')).to eq(1.0)
      expect(quality('q=-1')).to eq(0.0)
      expect(quality('q=0.7')).to eq(0.7)
    end

    it 'falls back to 1.0 for malformed values', :aggregate_failures do
      expect(quality('q=abc')).to eq(1.0)
      expect(quality('q=')).to eq(1.0)
      expect(quality('q=0.5=0.3')).to eq(1.0)
      expect(quality('q=', 'q=0.3')).to eq(1.0)
    end
  end

  describe '.best_score (private)' do
    def media_range(type, subtype, quality, position)
      Html2rss::Web::Feeds::FormatNegotiation::MediaRange.new(type:, subtype:, quality:, position:)
    end

    it 'returns the highest [quality, specificity, -position] among matching, acceptable ranges', :aggregate_failures do
      ranges = [
        media_range('application', '*', 0.2, 0),
        media_range('application', 'json', 0.9, 1),
        media_range('application', 'xml', 0.0, 2),
        media_range('text', 'html', 1.0, 3),
        media_range('application', 'json', 0.1, 4)
      ]

      expect(described_class.send(:best_score, ranges, %w[application/json application/xml])).to eq([0.9, 2, -1])
      expect(described_class.send(:best_score, ranges, ['application/xml'])).to eq([0.2, 1, 0])
      expect(described_class.send(:best_score, ranges, ['image/png'])).to be_nil
    end

    it 'ignores ranges with zero quality' do
      ranges = [media_range('application', 'xml', 0.0, 0)]

      expect(described_class.send(:best_score, ranges, ['application/xml'])).to be_nil
    end
  end

  describe Html2rss::Web::Feeds::FormatNegotiation::MediaRange do
    def range(type, subtype, quality: 1.0, position: 0)
      described_class.new(type:, subtype:, quality:, position:)
    end

    it 'ranks specificity', :aggregate_failures do
      expect(range('*', '*').specificity).to eq(0)
      expect(range('application', '*').specificity).to eq(1)
      expect(range('application', 'json').specificity).to eq(2)
      expect(range('*', 'json').specificity).to eq(2)
    end

    it 'matches candidates case-insensitively', :aggregate_failures do
      expect(range('*', '*').matches?('application/json')).to be(true)
      expect(range('application', '*').matches?('Application/JSON')).to be(true)
      expect(range('application', '*').matches?('text/xml')).to be(false)
      expect(range('application', 'json').matches?('APPLICATION/JSON')).to be(true)
      expect(range('application', 'json').matches?('application/xml')).to be(false)
      expect(range('text', 'json').matches?('application/json')).to be(false)
    end
  end
end
