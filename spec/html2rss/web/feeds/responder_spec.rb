# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'
require 'rack'

RSpec.describe Html2rss::Web::Feeds::Responder do
  let(:response) { Rack::Response.new }
  let(:result) do
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: nil,
      ttl_seconds: 600,
      cache_key: 'feed_result:test',
      error_message: nil,
      empty_reason: nil
    )
  end
  let(:static_config) do
    {
      channel: { url: 'https://example.com', ttl: 10 },
      strategy: :default
    }
  end

  before do
    allow(Html2rss::Web::LocalConfig).to receive(:find).with('example').and_return(static_config)
    allow(Html2rss::Web::Observability).to receive(:emit)
  end

  context 'with a cacheable success result' do
    subject(:write_response) do
      described_class.call(
        request: request_for(path: '/example', accept: 'application/xml'),
        target_kind: :static,
        identifier: 'example'
      )
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
      allow(Html2rss::Web::Feeds::Renderer).to receive(:render) do |_result, response:, **_kwargs|
        response.status = 200
        response['Content-Type'] = 'application/xml'
        response['Cache-Control'] = 'public, max-age=600'
        response['Vary'] = 'Accept, Host'
        '<rss/>'
      end
    end

    it 'writes the expected response tuple' do
      expect(response_tuple(write_response)).to eq([200, 'application/xml', '<rss/>'])
    end

    it 'resolves the source through the real request and source resolver path', :aggregate_failures do
      write_response

      expect_resolved_static_source
      expect_cache_headers
    end

    it 'emits success after writing the response' do
      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'success',
        details: include(
          strategy: :default, url: 'https://example.com', feed_name: 'example', cache: 'miss'
        ),
        level: :info
      )
    end

    it 'emits cache hit when the RenderResult is marked' do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result.with(cache_status: :hit))

      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'success',
        details: include(cache: 'hit'),
        level: :info
      )
    end

    it 'includes scraper status telemetry when FeedResult exposes status', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(status_telemetry_result)
      allow(Html2rss::Web::Feeds::Renderer).to receive(:render) do |_result, response:, **_kwargs|
        response.status = 200
        response['Content-Type'] = 'application/xml'
        '<rss/>'
      end

      described_class.call(
        request: request_for(path: '/example', accept: 'application/xml'),
        target_kind: :static,
        identifier: 'example'
      )

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'success',
        details: include(scraper_status: status_telemetry_feed.status.to_h),
        level: :info
      )
    end
  end

  context 'with an error result' do
    subject(:write_response) do
      described_class.call(
        request: request_for(path: '/example.json', accept: 'application/feed+json'),
        target_kind: :static,
        identifier: 'example.json'
      )
    end

    let(:result) do
      Html2rss::Web::Feeds::Contracts::RenderResult.new(
        status: :error,
        payload: nil,
        ttl_seconds: 600,
        cache_key: 'feed_result:error',
        decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
        error_message: 'timeout',
        empty_reason: nil
      )
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
    end

    it 'writes plain text error responses by default' do
      expect(response_tuple(write_response)).to eq(
        [500, 'text/plain; charset=utf-8', 'Failed to generate feed: Internal Server Error']
      )
    end

    it 'marks the response as non-cacheable', :aggregate_failures do
      write_response

      expect(response['Cache-Control']).to include('no-store')
      expect(response['Vary']).to eq('Sec-Fetch-Dest, Sec-Fetch-Mode, Accept')
    end

    it 'emits hard error from RenderResult fields including diagnostics', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
      attempts = [{ strategy: :default, items_count: 0, error_class: 'Timeout::Error' }]
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(
        Html2rss::Web::Feeds::Contracts::RenderResult.new(
          status: :error,
          decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
          ttl_seconds: 600,
          cache_key: 'feed_result:error-diag',
          error_message: 'timeout',
          diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics.from_attempts(attempts)
        )
      )

      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'failure',
        details: satisfy { |details|
          details[:error_message] == 'timeout' &&
            details[:strategy] == :default &&
            details[:url] == 'https://example.com' &&
            details[:feed_name] == 'example' &&
            details[:error_code] == 'INTERNAL_SERVER_ERROR' &&
            details[:strategy_attempts] == attempts
        },
        level: :error
      )
    end
  end

  context 'with an empty extraction result' do
    subject(:write_response) do
      described_class.call(
        request: request_for(path: '/example.json', accept: 'application/feed+json'),
        target_kind: :static,
        identifier: 'example.json'
      )
    end

    let(:result) do
      Html2rss::Web::Feeds::Contracts::RenderResult.new(
        status: :empty,
        payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
          feed: nil,
          site_title: 'https://example.com',
          url: 'https://example.com'
        ),
        ttl_seconds: 600,
        cache_key: 'feed_result:empty',
        decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
        empty_reason: 'content_extraction_empty',
        diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics.from_attempts(
          [
            { strategy: :default, items_count: 0, error_class: nil },
            { strategy: :botasaurus, items_count: 0, error_class: nil }
          ]
        )
      )
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
    end

    it 'returns 422 with the Decision message by default', :aggregate_failures do
      body = write_response

      expect(response_tuple(body)).to eq([422, 'text/plain; charset=utf-8', body])
      expect(body).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    end

    it 'emits blocked surface empty with cacheable telemetry', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
      blocked = Html2rss::Web::Feeds::Contracts::RenderResult.new(
        status: :empty,
        payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
          feed: nil,
          site_title: 'https://example.com',
          url: 'https://example.com'
        ),
        ttl_seconds: 600,
        cache_key: 'feed_result:blocked',
        decision: Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE,
        empty_reason: 'blocked_surface'
      )
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(blocked)

      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'failure',
        details: include(
          error_code: 'BLOCKED_SURFACE',
          reason: 'blocked_surface',
          cacheable: true
        ),
        level: :warn
      )
    end

    it 'emits empty extraction as a failure outcome' do # rubocop:disable RSpec/ExampleLength
      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'failure',
        details: include(
          strategy: :default,
          url: 'https://example.com',
          error_code: 'EXTRACTION_EMPTY',
          reason: 'content_extraction_empty',
          strategy_attempts: result.diagnostics.strategy_attempts
        ),
        level: :warn
      )
    end
  end

  context 'with an empty feed_empty result' do
    subject(:write_response) do
      described_class.call(
        request: request_for(path: '/example.json', accept: 'application/feed+json'),
        target_kind: :static,
        identifier: 'example.json'
      )
    end

    let(:result) do
      Html2rss::Web::Feeds::Contracts::RenderResult.new(
        status: :empty,
        payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
          feed: nil,
          site_title: 'https://example.com',
          url: 'https://example.com'
        ),
        ttl_seconds: 600,
        cache_key: 'feed_result:feed-empty',
        decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
        error_message: nil,
        empty_reason: 'feed_empty'
      )
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
    end

    it 'emits feed_empty as the failure reason' do
      write_response

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render',
        outcome: 'failure',
        details: include(
          strategy: :default,
          url: 'https://example.com',
          error_code: 'EXTRACTION_EMPTY',
          reason: 'feed_empty'
        ),
        level: :warn
      )
    end
  end

  context 'when response rendering fails after feed generation succeeds' do
    subject(:write_response) do
      described_class.call(
        request: request_for(path: '/example', accept: 'application/xml'),
        target_kind: :static,
        identifier: 'example'
      )
    end

    before do
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_return(result)
      allow(Html2rss::Web::Feeds::Renderer).to receive(:render).and_raise(StandardError, 'render failed')
    end

    it 'emits only the failure event' do
      expect { write_response }.to raise_error(StandardError, 'render failed')

      expect(Html2rss::Web::Observability).to have_received(:emit).once.with(
        event_name: 'feed.render',
        outcome: 'failure',
        details: satisfy { |details|
          details[:error_message] == 'render failed' &&
            details[:error_class] == 'StandardError' &&
            details[:error_code] == 'INTERNAL_SERVER_ERROR' &&
            details[:feed_name] == 'example'
        },
        level: :error
      )
    end
  end

  context 'when the request fails before rendering' do
    let(:attempts) { [{ strategy: :default, items_count: 0, error_class: 'Timeout::Error' }] }
    let(:decided) do
      Html2rss::Web::ErrorClassifier::DecidedError.new(
        Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE,
        diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics.from_attempts(attempts)
      )
    end

    before { allow(Html2rss::Web::Feeds::Service).to receive(:call).and_raise(decided) }

    it 'emits the decision, error and diagnostics for static feeds', :aggregate_failures do
      expect do
        described_class.call(request: request_for(path: '/example', accept: '*/*'),
                             target_kind: :static, identifier: 'example')
      end.to raise_error(decided)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'feed.render', outcome: 'failure', level: :warn,
        details: include(
          error_code: 'BLOCKED_SURFACE', error_class: 'Html2rss::Web::ErrorClassifier::DecidedError',
          error_message: decided.message, cacheable: true, strategy_attempts: attempts, feed_name: 'example'
        )
      )
    end

    it 'emits a server failure raised before rendering at error level' do
      server_error = Html2rss::Web::ErrorClassifier::DecidedError.new(
        Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR
      )
      allow(Html2rss::Web::Feeds::Service).to receive(:call).and_raise(server_error)

      expect do
        described_class.call(request: request_for(path: '/example', accept: '*/*'),
                             target_kind: :static, identifier: 'example')
      end.to raise_error(server_error)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(hash_including(level: :error))
    end

    it 'omits feed_name for token feeds', :aggregate_failures do
      expect do
        described_class.call(request: request_for(path: '/t', accept: '*/*'),
                             target_kind: :token, identifier: 'not-a-valid-token')
      end.to raise_error(StandardError)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(outcome: 'failure', details: satisfy { |details|
          details[:error_code] && !details.key?(:feed_name)
        })
      )
    end
  end

  context 'with the empty_reason_for helper' do
    def empty_with(reason)
      result.with(status: :empty, decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY,
                  empty_reason: reason)
    end

    it 'returns the reason' do
      expect(described_class.send(:empty_reason_for, empty_with('feed_empty'))).to eq('feed_empty')
    end

    it 'rejects missing or blank reasons', :aggregate_failures do
      [nil, ''].each do |reason|
        expect { described_class.send(:empty_reason_for, empty_with(reason)) }
          .to raise_error(ArgumentError, 'empty RenderResult requires empty_reason')
      end
    end
  end

  context 'with the failure_details helper' do
    it 'drops nil values', :aggregate_failures do
      details = described_class.send(
        :failure_details,
        error_code: 'X', error_class: nil, error_message: nil, cacheable: false,
        diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics.empty
      )

      expect(details).to eq(error_code: 'X', cacheable: false)
    end
  end

  context 'with the failure_details_for helper' do
    let(:failed) do
      result.with(status: :error, decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR,
                  error_class: 'Foo::Bar', error_message: 'internal detail')
    end

    it 'projects the decision, error class and internal message', :aggregate_failures do
      expect(described_class.send(:failure_details_for, failed)).to eq(
        error_code: 'INTERNAL_SERVER_ERROR', error_class: 'Foo::Bar',
        error_message: 'internal detail', cacheable: false
      )
    end

    it 'falls back to the client message without an internal message' do
      details = described_class.send(:failure_details_for, failed.with(error_message: nil, error_class: nil))

      expect(details).to eq(error_code: 'INTERNAL_SERVER_ERROR', error_message: 'Internal Server Error',
                            cacheable: false)
    end
  end

  context 'with the feed_status_details helper' do
    def with_feed(feed)
      result.with(payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(feed:, site_title: 'x', url: 'u'))
    end

    it 'is empty without a payload or feed', :aggregate_failures do
      expect(described_class.send(:feed_status_details, result)).to eq({})
      expect(described_class.send(:feed_status_details, with_feed(nil))).to eq({})
    end
  end

  context 'with the render_details helper' do
    let(:source) do
      Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
        source_kind: :static, cache_identity: 'c', generator_input: {}, ttl_seconds: 1,
        url: 'https://example.com', strategy: nil, feed_name: nil, directory_defaults: {}, request_params: {}
      )
    end

    it 'includes url and extras only for feeds without a strategy or name' do
      expect(described_class.send(:render_details, source, cache: 'miss'))
        .to eq(url: 'https://example.com', cache: 'miss')
    end

    it 'adds strategy and, for static feeds, the feed name', :aggregate_failures do
      with_strategy = source.with(strategy: :default, feed_name: 'id')

      expect(described_class.send(:render_details, with_strategy, cache: 'hit'))
        .to eq(url: 'https://example.com', cache: 'hit', strategy: :default, feed_name: 'id')
      expect(described_class.send(:render_details, with_strategy.with(feed_name: nil)))
        .to eq(url: 'https://example.com', strategy: :default)
    end
  end

  private

  # @param path [String]
  # @param accept [String]
  # @return [Rack::Request]
  def request_for(path:, accept:)
    rack_response = response

    Rack::Request.new(
      Rack::MockRequest.env_for(path, 'HTTP_ACCEPT' => accept)
    ).tap do |request|
      request.define_singleton_method(:response) { rack_response }
    end
  end

  # @param body [String]
  # @return [Array<(Integer, String, String)>]
  def response_tuple(body)
    [response.status, response['Content-Type'], body]
  end

  # @return [void]
  def expect_resolved_static_source
    expect(Html2rss::Web::Feeds::Service).to have_received(:call).with(
      have_attributes(
        source_kind: :static,
        cache_identity: a_string_starting_with('static:example:'),
        generator_input: include(strategy: :default, channel: { url: 'https://example.com', ttl: 10 }),
        ttl_seconds: 600
      )
    )
  end

  # @return [void]
  def expect_cache_headers
    expect(response['Cache-Control']).to include('max-age=600')
    expect(response['Cache-Control']).to include('public')
    expect(response['Vary']).to eq('Accept, Host')
  end

  # @return [Html2rss::FeedResult]
  def status_telemetry_feed
    @status_telemetry_feed ||= instance_double(
      Html2rss::FeedResult,
      empty?: false,
      status: Html2rss::Status.build(articles: [], dedup_dropped: 0)
    )
  end

  # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
  def status_telemetry_result # rubocop:disable Metrics/MethodLength
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
        feed: status_telemetry_feed,
        site_title: 'Example',
        url: 'https://example.com'
      ),
      ttl_seconds: 600,
      cache_key: 'feed_result:status',
      error_message: nil,
      empty_reason: nil
    )
  end
end
