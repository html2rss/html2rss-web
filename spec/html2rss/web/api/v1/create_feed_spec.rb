# frozen_string_literal: true

require 'spec_helper'
require 'rack/mock'
require 'protocol/rack'
require 'protocol/http1'
require 'io/stream'

# rubocop:disable-next RSpec/MultipleMemoizedHelpers, RSpec/MultipleExpectations, Layout/LineLength
RSpec.describe Html2rss::Web::Api::V1::CreateFeed do
  let(:account) { { username: 'alice', token: 'tok', allowed_urls: ['*'] } }
  let(:feed_result) do
    instance_double(Html2rss::FeedResult,
                    to_json_feed: { items: [{ title: 'First', url: 'https://example.com/1',
                                              date_published: '2024-01-05T10:00:00+00:00',
                                              content_text: 'x' * 300 }] })
  end
  let(:payload) do
    instance_double(Html2rss::Web::Feeds::Contracts::RenderPayload, site_title: 'Site Title', feed: feed_result)
  end
  let(:result) { instance_double(Html2rss::Web::Feeds::Contracts::RenderResult, status: :ok, payload:) }
  let(:body) { { url: 'https://example.com/news' } }
  let(:content_type) { 'application/json' }
  let(:env_overrides) { {} }
  let(:request) do
    json = body.is_a?(String) ? body : body.to_json
    env = Rack::MockRequest.env_for('/api/v1/feeds', method: 'POST', input: json, 'CONTENT_TYPE' => content_type,
                                                     **env_overrides)
    Rack::Request.new(env).tap { |r| r.define_singleton_method(:response) { @response ||= Rack::Response.new } }
  end

  before do
    allow(Html2rss::Web::Flags).to receive_messages(auto_source_enabled?: true, customize_enabled?: false)
    allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(account)
    allow(Html2rss::Web::FeedToken).to receive(:generate).and_return('feed-token')
    allow(Html2rss::Web::Feeds::SourceResolver).to receive(:call).and_return(:resolved)
    allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
    allow(Html2rss::Web::Observability).to receive(:emit)
  end

  def failed_result(decision:, diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics::EMPTY, **source)
    instance_double(Html2rss::Web::Feeds::Contracts::RenderResult, status: :error, decision:, diagnostics:,
                                                                   error_class: nil, error_message: nil, **source)
  end

  describe '.call' do
    it 'authenticates the incoming request' do
      described_class.call(request)

      expect(Html2rss::Web::Auth).to have_received(:authenticate).with(request)
    end

    it 'returns the created feed payload with a 201 status', :aggregate_failures do
      response = described_class.call(request)

      expect(request.response.status).to eq(201)
      expect(response[:meta]).to eq(created: true)
      expect(response[:data][:feed]).to include(name: 'Site Title', url: 'https://example.com/news',
                                                feed_token: 'feed-token')
      expect(response[:data][:feed].keys).to match_array(described_class::FEED_ATTRIBUTE_KEYS)
    end

    it 'stamps created_at and updated_at identically as ISO 8601', :aggregate_failures do
      feed = described_class.call(request)[:data][:feed]

      expect(feed[:created_at]).to eq(feed[:updated_at])
      expect { Time.iso8601(feed[:created_at]) }.not_to raise_error
    end

    it 'emits a success event', :aggregate_failures do
      described_class.call(request)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.create', outcome: 'success', details: { url: 'https://example.com/news' }, level: :info
      )
    end

    it 'emits a failure event and re-raises', :aggregate_failures do
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(nil)

      expect do
        described_class.call(request)
      end.to raise_error(Html2rss::Web::UnauthorizedError, 'Authentication required')
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(event_name: 'feed.create', outcome: 'failure', level: :warn,
                       details: hash_including(error_code: 'UNAUTHORIZED', error_class: 'Html2rss::Web::UnauthorizedError',
                                               error_message: 'Authentication required'))
      )
    end

    it 'logs the underlying failure when extraction errors', :aggregate_failures do
      failed = failed_result(decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
                             error_class: 'ArgumentError', error_message: 'wrong number of arguments')
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(failed)

      expect { described_class.call(request) }.to raise_error(Html2rss::Web::ErrorClassifier::DecidedError)
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(outcome: 'failure',
                       details: hash_including(error_code: 'INTERNAL_SERVER_ERROR', error_class: 'ArgumentError',
                                               error_message: 'wrong number of arguments'))
      )
    end

    it 'includes the url in failure details once params are built', :aggregate_failures do
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(false)

      expect { described_class.call(request) }.to raise_error(Html2rss::Web::AutoSourceDisabledError)
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(outcome: 'failure', details: hash_including(url: 'https://example.com/news'))
      )
    end

    it 'omits the url from failure details when params were never built' do
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(nil)
      expect { described_class.call(request) }.to raise_error(Html2rss::Web::UnauthorizedError)

      expect(Html2rss::Web::Observability).to have_received(:emit)
        .with(hash_including(outcome: 'failure', details: satisfy { |d| !d.key?(:url) }))
    end

    it 'fails when the feed token cannot be minted' do
      allow(Html2rss::Web::FeedToken).to receive(:generate).and_return(nil)

      expect do
        described_class.call(request)
      end.to raise_error(Html2rss::Web::InternalServerError, 'Failed to create feed')
    end

    it 'mints the token for the account username and validated url, then resolves it', :aggregate_failures do
      described_class.call(request)

      expect(Html2rss::Web::FeedToken).to have_received(:generate)
        .with('alice', 'https://example.com/news', strategy: nil, selectors: nil, options: nil)
      expect(Html2rss::Web::Feeds::SourceResolver).to have_received(:call).with(
        have_attributes(target_kind: :token, feed_name: nil, token: 'feed-token', params: {}, purpose: 'create')
      )
      expect(Html2rss::Web::Feeds::Service).to have_received(:call).with(:resolved)
    end

    it 'raises a decided error when extraction is not ok' do
      decision = Html2rss::Web::ErrorClassifier.classify(Html2rss::Web::BadRequestError.new('x'))
      diagnostics = Html2rss::Web::ErrorClassifier::Diagnostics.new(
        strategy_attempts: [], request_id: 'rid', strategy_used: nil, render_ms: nil, error_category: nil,
        timeout_phase: nil, surface_category: nil
      )
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(failed_result(decision:, diagnostics:))

      expect { described_class.call(request) }
        .to raise_error(Html2rss::Web::ErrorClassifier::DecidedError) { |e| expect(e.diagnostics).to eq(diagnostics) }
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(outcome: 'failure', details: hash_including(request_id: 'rid'))
      )
    end
  end

  describe 'the preview' do
    let(:config) { { channel: { url: 'https://example.com/news' } } }
    let(:run) do
      instance_double(Html2rss::Curation::Test::Result, feed_result:, error: nil, item_count: 1, items: [],
                                                        quality_report: nil, failure_kind: nil,
                                                        validation_issues: nil, dom_outline: [])
    end

    # Runs the scrape block the way Feeds::Service does on a cache miss.
    def scrape_through_block
      allow(Html2rss::Web::Feeds::Service).to receive(:call) do |_source, &extract|
        extract.call(config)
        result
      end
    end

    before { allow(Html2rss::Web::Api::V1::Customize::Preview).to receive(:extract).and_return(run) }

    it 'lists the feed\'s own items with the excerpt the page shows, without Customize', :aggregate_failures do
      preview = described_class.call(request)[:data][:preview]

      expect(preview).to eq(
        item_count: 1,
        sample_items: [{ title: 'First', url: 'https://example.com/1', published_at: '2024-01-05T10:00:00+00:00',
                         excerpt: 'x' * 240 }]
      )
      expect(Html2rss::Web::Api::V1::Customize::Preview).not_to have_received(:extract)
    end

    context 'with Customize off, where create still makes the one core run' do
      before { scrape_through_block }

      it 'raises the error core reports, as feed_result would', :aggregate_failures do
        error = Html2rss::NoItemsError.new('none')
        allow(run).to receive_messages(feed_result: nil, error:)

        expect { described_class.call(request) }.to raise_error(error)
      end

      it 'lets core raise its own error for a schema failure' do
        allow(run).to receive_messages(feed_result: nil, error: nil)
        allow(Html2rss).to receive(:feed_result).with(config, request_id: nil).and_raise(Html2rss::ConfigError, 'bad')

        expect { described_class.call(request) }.to raise_error(Html2rss::ConfigError, 'bad')
      end
    end

    context 'with Customize on' do
      before do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(true)
        scrape_through_block
      end

      it 'makes the one core run and adds its Customize fields', :aggregate_failures do
        preview = described_class.call(request)[:data][:preview]

        expect(Html2rss::Web::Api::V1::Customize::Preview).to have_received(:extract).with(config).once
        expect(preview.keys).to include(:item_count, :sample_items, :quality_report, :failure_kind, :dom_outline)
      end

      it 'serves the scrape the run carries' do
        allow(Html2rss::Web::Feeds::Service).to receive(:call) do |_source, &extract|
          expect(extract.call(config)).to be(feed_result)
          result
        end

        described_class.call(request)
      end

      it 'raises the error core reports, as feed_result would', :aggregate_failures do
        error = Html2rss::NoItemsError.new('none')
        allow(run).to receive_messages(feed_result: nil, error:)

        allow(Html2rss::Web::Feeds::Service).to receive(:call) { |_source, &extract| extract.call(config) }

        expect { described_class.call(request) }.to raise_error(error)
      end

      it 'lets core raise its own error for a schema failure', :aggregate_failures do
        allow(run).to receive_messages(feed_result: nil, error: nil)
        allow(Html2rss).to receive(:feed_result).with(config, request_id: nil).and_raise(Html2rss::ConfigError, 'bad')
        allow(Html2rss::Web::Feeds::Service).to receive(:call) { |_source, &extract| extract.call(config) }

        expect { described_class.call(request) }.to raise_error(Html2rss::ConfigError, 'bad')
      end

      it 'sends the items alone when the feed cache answered' do
        allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)

        expect(described_class.call(request)[:data][:preview].keys).to contain_exactly(:item_count, :sample_items)
      end
    end
  end

  describe 'feed name resolution' do
    it 'prefers the requested name (trimmed)' do
      payload_body = { url: 'https://example.com/news', name: '  My Feed ' }
      req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: payload_body.to_json,
                                                             'CONTENT_TYPE' => 'application/json'))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }

      expect(described_class.call(req)[:data][:feed][:name]).to eq('My Feed')
    end

    it 'treats a blank name as absent and uses the site title' do
      payload_body = { url: 'https://example.com/news', name: '   ' }
      req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: payload_body.to_json,
                                                             'CONTENT_TYPE' => 'application/json'))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }

      expect(described_class.call(req)[:data][:feed][:name]).to eq('Site Title')
    end

    it 'falls back to the url-derived channel title' do
      allow(payload).to receive(:site_title).and_return('')

      expect(described_class.call(request)[:data][:feed][:name]).to eq('example.com: News')
    end
  end

  describe 'input validation' do
    def error_for(body_hash, **)
      req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: body_hash.is_a?(String) ? body_hash : body_hash.to_json,
                                                             'CONTENT_TYPE' => 'application/json', **))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }
      described_class.call(req)
    end

    def feed_url_for(raw)
      error_for({ url: raw })[:data][:feed][:url]
    end

    it 'requires a url', :aggregate_failures do
      expect { error_for({}) }.to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
      expect { error_for({ url: '   ' }) }.to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
      expect { error_for({ url: nil }) }.to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
    end

    it 'rejects malformed urls' do
      expect do
        error_for({ url: 'ftp://example.com' })
      end.to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
    end

    it 'rejects urls outside the account allow-list' do
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(account.merge(allowed_urls: ['https://other.com/*']))

      expect { error_for({ url: 'https://example.com/x' }) }
        .to raise_error(Html2rss::Web::ForbiddenError, 'URL not allowed for this account')
    end

    it 'normalizes bare hostnames, protocol-relative urls and trims whitespace', :aggregate_failures do
      expect(feed_url_for('example.com/news')).to eq('https://example.com/news')
      expect(feed_url_for('//example.com/news')).to eq('https://example.com/news')
      expect(feed_url_for('  https://example.com/news  ')).to eq('https://example.com/news')
      expect(feed_url_for('localhost:3000/x')).to eq('https://localhost:3000/x')
      expect(feed_url_for('127.0.0.1:8080')).to eq('https://127.0.0.1:8080/')
      expect(feed_url_for('EXAMPLE.COM?q=1')).to eq('https://example.com/?q=1')
    end

    it 'trims trailing whitespace before hostname detection' do
      expect(feed_url_for("example.com/news \n")).to eq('https://example.com/news')
    end

    it 'reads form params when no content type is sent' do
      req = Rack::Request.new(Rack::MockRequest.env_for('/?url=https%3A%2F%2Fq.example.com%2F', method: 'POST'))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }

      expect(described_class.call(req)[:data][:feed][:url]).to eq('https://q.example.com/')
    end

    it 'does not treat non-hostnames as urls', :aggregate_failures do
      expect { error_for({ url: 'not a host' }) }.to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
      expect { error_for({ url: 'example' }) }.to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
    end

    it 'rejects invalid or non-object JSON bodies', :aggregate_failures do
      expect { error_for('{nope') }.to raise_error(Html2rss::Web::BadRequestError, 'Invalid JSON payload')
      expect { error_for('[1]') }.to raise_error(Html2rss::Web::BadRequestError, 'Invalid JSON payload')
    end

    it 'treats an empty JSON body as missing url' do
      expect { error_for('  ') }.to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
    end

    it 'merges query params under the JSON body', :aggregate_failures do
      req = Rack::Request.new(Rack::MockRequest.env_for('/?url=https://query.example.com/&name=Q', method: 'POST',
                                                                                                   input: { name: 'Body' }.to_json,
                                                                                                   'CONTENT_TYPE' => 'application/json'))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }
      feed = described_class.call(req)[:data][:feed]

      expect(feed[:url]).to eq('https://query.example.com/')
      expect(feed[:name]).to eq('Body')
    end

    it 'reads form params for non-JSON requests' do
      req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: 'url=https%3A%2F%2Fform.example.com%2F',
                                                             'CONTENT_TYPE' => 'application/x-www-form-urlencoded'))
      req.define_singleton_method(:response) { @response ||= Rack::Response.new }

      expect(described_class.call(req)[:data][:feed][:url]).to eq('https://form.example.com/')
    end

    describe 'direct input parsing' do
      let(:input) { Html2rss::Web::Api::V1::CreateFeed::Input }

      def rack_request(input_body, **env)
        Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: input_body, **env))
      end

      def json_request(hash_or_string)
        raw = hash_or_string.is_a?(String) ? hash_or_string : hash_or_string.to_json
        rack_request(raw, 'CONTENT_TYPE' => 'application/json')
      end

      it 'strips the optional name and drops blank names', :aggregate_failures do
        expect(input.call(json_request(url: 'https://example.com', name: '  My Feed '), account).name).to eq('My Feed')
        expect(input.call(json_request(url: 'https://example.com', name: '   '), account).name).to be_nil
        expect(input.call(json_request(url: 'https://example.com'), account).name).to be_nil
      end

      it 'trims leading whitespace before hostname detection' do
        expect(input.call(json_request(url: " \n example.com/news"), account).url).to eq('https://example.com/news')
      end

      it 'does not prefix urls that already carry a scheme', :aggregate_failures do
        expect { input.call(json_request(url: 'a.bc://example.com'), account) }
          .to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
        expect(input.call(json_request(url: 'HTTP://Example.com/x'), account).url).to eq('http://example.com/x')
      end

      it 'treats a whitespace-only JSON body as missing params', :aggregate_failures do
        [" \n\t ", ''].each do |raw|
          expect { input.call(json_request(raw), account) }
            .to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
        end
      end

      it 'detects JSON only from the CONTENT_TYPE header' do
        req = rack_request('url=https%3A%2F%2Fform.example.com%2F',
                           'CONTENT_TYPE' => 'application/x-www-form-urlencoded',
                           'HTTP_ACCEPT' => 'application/json')

        expect(input.call(req, account).url).to eq('https://form.example.com/')
      end

      it 'reads JsonBody::MAX_BYTES + 1 bytes of a JSON body, then discards the rest', :aggregate_failures do
        limit = Html2rss::Web::Api::V1::JsonBody::MAX_BYTES
        io = StringIO.new("{\"url\":\"https://example.com/\",\"pad\":\"#{'a' * (limit * 2)}\"}")
        allow(io).to receive(:read).and_call_original
        req = rack_request(io, 'CONTENT_TYPE' => 'application/json', 'CONTENT_LENGTH' => '10')

        expect { input.call(req, account) }.to raise_error(Html2rss::Web::BadRequestError, 'Payload too large')
        expect(io).to have_received(:read).with(limit + 1)
        expect(io).not_to be_closed
      end
    end

    describe 'selectors' do
      let(:selectors) { { items: { selector: 'article' } } }
      let(:body) { { url: 'https://example.com/news', selectors: } }

      it 'signs validated selectors when customize is enabled' do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(true)
        described_class.call(request)

        expect(Html2rss::Web::FeedToken).to have_received(:generate)
          .with('alice', 'https://example.com/news', strategy: nil, selectors:, options: nil)
      end

      it 'forbids selectors while customize is disabled', :aggregate_failures do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(false)

        expect { described_class.call(request) }
          .to raise_error(Html2rss::Web::ForbiddenError, 'Customize is disabled')
        expect(Html2rss::Web::FeedToken).not_to have_received(:generate)
      end

      it 'does not consult the flag when no selectors are sent' do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(false)
        req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: { url: 'https://example.com/news' }.to_json,
                                                               'CONTENT_TYPE' => 'application/json'))
        req.define_singleton_method(:response) { @response ||= Rack::Response.new }

        expect { described_class.call(req) }.not_to raise_error
      end
    end

    describe 'options' do
      let(:options) { { filters: { exclude: [{ field: 'title', contains: 'Ad' }] }, channel: { language: 'de' } } }
      let(:body) { { url: 'https://example.com/news', name: 'News', strategy: 'default', **options } }

      it 'signs the allow-listed top-level options and the strategy when customize is enabled' do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(true)
        described_class.call(request)

        expect(Html2rss::Web::FeedToken).to have_received(:generate)
          .with('alice', 'https://example.com/news', strategy: 'default', selectors: nil, options:)
      end

      it 'forbids options while customize is disabled', :aggregate_failures do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(false)
        body.delete(:strategy)

        expect { described_class.call(request) }
          .to raise_error(Html2rss::Web::ForbiddenError, 'Customize is disabled')
        expect(Html2rss::Web::FeedToken).not_to have_received(:generate)
      end

      it 'rejects auto_source options beside the sent selectors' do
        allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(true)
        body.merge!(selectors: { items: { selector: 'article' } }, auto_source: { cleanup: { keep_sponsored: true } })

        expect { described_class.call(request) }
          .to raise_error(Html2rss::Web::BadRequestError, 'auto_source options require automatic extraction')
      end
    end

    describe 'strategy' do
      let(:body) { { url: 'https://example.com/news', strategy: } }
      let(:strategy) { ' botasaurus ' }

      before { allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(true) }

      it 'signs a published strategy with Customize' do
        described_class.call(request)

        expect(Html2rss::Web::FeedToken).to have_received(:generate)
          .with('alice', 'https://example.com/news', strategy: 'botasaurus', selectors: nil, options: nil)
      end

      %w[nope faraday].each do |name|
        it "rejects #{name}, which GET /strategies does not publish, before minting", :aggregate_failures do
          body[:strategy] = name

          expect { described_class.call(request) }.to raise_error(Html2rss::Web::BadRequestError, 'Unsupported strategy')
          expect(Html2rss::Web::FeedToken).not_to have_received(:generate)
        end
      end

      %w[nope faraday default].each do |name|
        it "ignores #{name} while customize is disabled, like create always did", :aggregate_failures do
          allow(Html2rss::Web::Flags).to receive(:customize_enabled?).and_return(false)
          body[:strategy] = name
          described_class.call(request)

          expect(Html2rss::Web::FeedToken).to have_received(:generate)
            .with('alice', 'https://example.com/news', strategy: nil, selectors: nil, options: nil)
        end
      end

      it 'treats a blank strategy as the gem default', :aggregate_failures do
        body[:strategy] = '  '
        described_class.call(request)

        expect(Html2rss::Web::FeedToken).to have_received(:generate)
          .with('alice', 'https://example.com/news', strategy: nil, selectors: nil, options: nil)
      end
    end

    describe 'body limit' do
      let(:limit) { Html2rss::Web::Api::V1::JsonBody::MAX_BYTES }

      def body_of(size)
        prefix = '{"url":"https://example.com/","pad":"'
        suffix = '"}'
        prefix + ('a' * (size - prefix.bytesize - suffix.bytesize)) + suffix
      end

      it 'accepts a body of exactly JsonBody::MAX_BYTES' do
        expect { error_for(body_of(limit)) }.not_to raise_error
      end

      it 'rejects a body one byte over, by content length', :aggregate_failures do
        expect { error_for(body_of(limit + 1)) }.to raise_error(Html2rss::Web::BadRequestError, 'Payload too large')
      end

      it 'rejects an oversized body even when content length is understated' do
        req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: body_of(limit + 1),
                                                               'CONTENT_TYPE' => 'application/json', 'CONTENT_LENGTH' => '10'))
        req.define_singleton_method(:response) { @response ||= Rack::Response.new }

        expect { described_class.call(req) }.to raise_error(Html2rss::Web::BadRequestError, 'Payload too large')
      end

      it 'rejects oversized form submissions by declared content length' do
        req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: 'url=x',
                                                               'CONTENT_TYPE' => 'application/x-www-form-urlencoded',
                                                               'CONTENT_LENGTH' => (limit + 1).to_s))

        expect { described_class.call(req) }.to raise_error(Html2rss::Web::BadRequestError, 'Payload too large')
      end

      it 'accepts form submissions at exactly the limit by declared content length' do
        req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: 'url=https%3A%2F%2Fa.example.com%2F',
                                                               'CONTENT_TYPE' => 'application/x-www-form-urlencoded',
                                                               'CONTENT_LENGTH' => limit.to_s))
        req.define_singleton_method(:response) { @response ||= Rack::Response.new }

        expect { described_class.call(req) }.not_to raise_error
      end

      it 'rewinds the body after reading' do
        req = Rack::Request.new(Rack::MockRequest.env_for('/', method: 'POST', input: { url: 'https://example.com/' }.to_json,
                                                               'CONTENT_TYPE' => 'application/json'))
        req.define_singleton_method(:response) { @response ||= Rack::Response.new }
        described_class.call(req)

        expect(req.body.read).to include('example.com')
      end
    end
  end

  describe 'a request body that cannot be read' do
    let(:app) { Html2rss::Web::App.freeze.app }
    let(:json) { 'application/json' }
    let(:form) { 'application/x-www-form-urlencoded' }
    let(:failing_body) do
      Class.new do
        def initialize(error) = @error = error
        def read(*) = raise(@error)
        def rewind = 0
      end
    end

    # A body read by the server's own HTTP/1 parser, as Falcon hands it to the app.
    def wire_input(headers, payload)
      reader, writer = IO.pipe
      writer.write("POST /api/v1/feeds HTTP/1.1\r\nHost: a.example\r\n#{headers}\r\n#{payload}")
      writer.close
      connection = Protocol::HTTP1::Connection.new(IO::Stream::Buffered.wrap(reader))
      Protocol::Rack::Input.new(connection.read_request.last)
    end

    def post_with(input, content_type)
      env = Rack::MockRequest.env_for('/api/v1/feeds', method: 'POST', 'CONTENT_TYPE' => content_type,
                                                       'HTTP_AUTHORIZATION' => 'Bearer tok',
                                                       'REMOTE_ADDR' => '203.0.113.5')
      env['rack.input'] = input
      Rack::MockResponse.new(*app.call(env))
    end

    def expect_incomplete(response)
      expect(response.status).to eq(400)
      expect(JSON.parse(response.body)).to include('error' => include('message' => 'Incomplete request body'))
    end

    kinds = %w[json form]
    {
      'ends before its declared length' => ["Content-Length: 100\r\n", 'url=x'],
      'ends inside a chunk' => ["Transfer-Encoding: chunked\r\n", "5\r\nabc"],
      'has a malformed chunk size' => ["Transfer-Encoding: chunked\r\n", "zz\r\nabc"],
      'has a malformed chunk end' => ["Transfer-Encoding: chunked\r\n", "3\r\nabcXX"]
    }.each do |name, (headers, payload)|
      kinds.each do |kind|
        it "answers 400 for a #{kind} body that #{name}" do
          post_response = post_with(wire_input(headers, payload), public_send(kind.to_sym))

          expect_incomplete(post_response)
        end
      end
    end

    [IOError, EOFError, Protocol::HTTP::RemoteError, Protocol::HTTP1::BadRequest].each do |error|
      kinds.each do |kind|
        it "answers 400 for a #{kind} body whose read raises #{error}" do
          expect_incomplete(post_with(failing_body.new(error), public_send(kind.to_sym)))
        end
      end
    end

    it 'lets a failure outside the body read surface' do
      allow(Html2rss::Web::Api::V1::PageUrl).to receive(:required).and_raise(IOError, 'not a body read')

      env = Rack::MockRequest.env_for('/api/v1/feeds', method: 'POST', input: '{"url":"https://example.com/"}',
                                                       'CONTENT_TYPE' => json)

      expect { described_class.call(Rack::Request.new(env)) }.to raise_error(IOError, 'not a body read')
    end
  end
end
