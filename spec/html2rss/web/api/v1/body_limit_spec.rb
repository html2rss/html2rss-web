# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'
require 'stringio'

RSpec.describe 'request body limit', type: :request do
  let(:app) { Html2rss::Web::App.freeze.app }
  let(:token) { 'CHANGE_ME_ADMIN_TOKEN' }
  let(:url) { 'https://example.com/articles' }
  let(:limit) { Html2rss::Web::Api::V1::JsonBody::MAX_BYTES }

  # An input without a declared length that counts the bytes handed to its readers.
  let(:counting_input) do
    Class.new do
      attr_reader :consumed

      def initialize(data)
        @io = StringIO.new(data)
        @consumed = 0
      end

      def read(length = nil, buffer = nil)
        chunk = @io.read(length)
        @consumed += chunk.to_s.bytesize
        buffer ? buffer.replace(chunk.to_s) && chunk && buffer : chunk
      end

      def gets(*) = @io.gets(*).tap { @consumed += it.to_s.bytesize }
      def each(&) = @io.each(&)
      def rewind = @io.rewind
      def close = @closed = true
      def closed? = @closed == true
    end
  end

  around { |example| ClimateControl.modify(AUTO_SOURCE_ENABLED: 'true') { example.run } }

  before do
    feed = instance_double(Html2rss::FeedResult, to_json_feed: { items: [] })
    payload = instance_double(Html2rss::Web::Feeds::Contracts::RenderPayload, site_title: 'Site', feed:)
    result = instance_double(Html2rss::Web::Feeds::Contracts::RenderResult, status: :ok, payload:)
    allow(Html2rss::Web::Feeds::SourceResolver).to receive(:call).and_return(:resolved)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
  end

  def content_type(kind)
    case kind
    when 'JSON' then 'application/json'
    when 'urlencoded' then 'application/x-www-form-urlencoded'
    else 'multipart/form-data; boundary=XBOUNDARY'
    end
  end

  def body_for(kind, padding)
    case kind
    when 'JSON' then { url:, padding: }.to_json
    when 'urlencoded' then "url=#{Rack::Utils.escape(url)}&padding=#{padding}"
    else
      ["--XBOUNDARY\r\nContent-Disposition: form-data; name=\"url\"\r\n\r\n#{url}\r\n",
       "--XBOUNDARY\r\nContent-Disposition: form-data; name=\"upload\"; filename=\"a.bin\"\r\n",
       "Content-Type: application/octet-stream\r\n\r\n#{padding}\r\n--XBOUNDARY--\r\n"].join
    end
  end

  # Records the tempfiles Rack creates during the example, so only this example's files are checked.
  def track_tempfiles
    created = []
    allow(Tempfile).to(receive(:new).and_wrap_original { |original, *args| original.call(*args).tap { created << it } })
    created
  end

  def file_part(index)
    "--XBOUNDARY\r\nContent-Disposition: form-data; name=\"f#{index}\"; filename=\"f#{index}.bin\"\r\n\r\nabc\r\n"
  end

  def post_feed(input, kind, auth: true, declared: nil)
    env = Rack::MockRequest.env_for('/api/v1/feeds', method: 'POST', 'CONTENT_TYPE' => content_type(kind),
                                                     'REMOTE_ADDR' => '203.0.113.9')
    env['HTTP_AUTHORIZATION'] = "Bearer #{token}" if auth
    env['rack.input'] = input
    env.delete('CONTENT_LENGTH')
    env['CONTENT_LENGTH'] = declared.to_s if declared
    Rack::MockResponse.new(*app.call(env))
  end

  %w[JSON urlencoded multipart].each do |kind|
    describe "a #{kind} body without a declared length" do
      it 'answers 400 once over the limit and reads at most one byte past it', :aggregate_failures do
        created = track_tempfiles
        input = counting_input.new(body_for(kind, 'x' * (30 * 1024 * 1024)))
        response = post_feed(input, kind)

        expect(response.status).to eq(400)
        expect(JSON.parse(response.body).dig('error', 'message')).to eq('Payload too large')
        expect(input.consumed).to be <= limit + 1 + Html2rss::Web::Api::V1::JsonBody::DISCARD_BYTES
        expect(created).to all(satisfy { it.path.nil? })
        expect(input).to be_closed
      end

      it 'reads a body just over the limit to its end and leaves it open', :aggregate_failures do
        data = body_for(kind, 'x' * limit)
        input = counting_input.new(data)

        expect(post_feed(input, kind).status).to eq(400)
        expect(input.consumed).to eq(data.bytesize)
        expect(input).not_to be_closed
      end

      it 'reads nothing of a body whose declared length is over the limit', :aggregate_failures do
        input = counting_input.new(body_for(kind, 'x' * (limit * 4)))

        expect(post_feed(input, kind, declared: limit + 1).status).to eq(400)
        expect(input.consumed).to eq(0)
        expect(input).not_to be_closed
      end

      it 'answers 401 without reading the body when credentials are missing', :aggregate_failures do
        input = counting_input.new(body_for(kind, 'x' * (limit * 4)))
        response = post_feed(input, kind, auth: false)

        expect(response.status).to eq(401)
        expect(input.consumed).to eq(0)
      end

      it 'creates the feed just under the limit and leaves no temporary file', :aggregate_failures do
        created = track_tempfiles
        input = counting_input.new(body_for(kind, 'x' * (limit - body_for(kind, '').bytesize - 64)))
        response = post_feed(input, kind)

        expect(response.status).to eq(201)
        expect(input.consumed).to be <= limit + 1
        expect(created).to all(satisfy { it.path.nil? })
      end
    end
  end

  describe 'a multipart body that fails to parse' do
    it 'answers 400 and removes the files of a truncated body', :aggregate_failures do
      created = track_tempfiles
      cut = "--XBOUNDARY\r\nContent-Disposition: form-data; name=\"g\"; filename=\"g.bin\"\r\n\r\nab"
      truncated = "#{file_part(1)}#{cut}"
      response = post_feed(counting_input.new(truncated), 'multipart')

      expect(response.status).to eq(400)
      expect(created).not_to be_empty
      expect(created).to all(satisfy { it.path.nil? })
    end

    it 'answers 400 and removes the files of a body with too many parts', :aggregate_failures do
      created = track_tempfiles
      parts = "#{(1..130).map { file_part(it) }.join}--XBOUNDARY--\r\n"
      response = post_feed(counting_input.new(parts), 'multipart')

      expect(response.status).to eq(400)
      expect(created).not_to be_empty
      expect(created).to all(satisfy { it.path.nil? })
    end
  end

  describe 'a body that stalls after the limit' do
    it 'is closed once the request timeout passes, and answers 400', :aggregate_failures do
      allow(Html2rss::Web::RuntimeEnv).to receive(:request_timeout_seconds).and_return(0.2)
      stalled = Class.new(counting_input) do
        def read(length = nil, buffer = nil) = @consumed.positive? ? sleep(5) : super
      end
      input = stalled.new(body_for('JSON', 'x' * limit))
      response = post_feed(input, 'JSON')

      expect(response.status).to eq(400)
      expect(input).to be_closed
    end
  end
end
