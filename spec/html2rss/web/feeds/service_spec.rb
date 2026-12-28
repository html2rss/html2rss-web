# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::Service do
  subject(:result) { described_class.call(resolved_source) }

  let(:resolved_source) do
    Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
      source_kind: :static,
      cache_identity: 'example-feed:abc123',
      generator_input: {
        channel: { url: 'https://example.com/articles' },
        auto_source: {}
      },
      ttl_seconds: 900,
      url: 'https://example.com/articles',
      strategy: nil,
      feed_name: 'example.com/articles',
      directory_defaults: {},
      request_params: {}
    )
  end

  def fetched(source) = Html2rss::Web::Feeds::GeneratorInput.with_caller(source.generator_input, source.purpose)

  before do
    Html2rss::Web::Feeds::Cache.clear!
    Html2rss::Web::Feeds::LastResults.clear!
  end

  context 'when feed generation succeeds with items' do
    let(:feed_result) { instance_double(Html2rss::FeedResult, empty?: false, channel_title: nil) }

    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_return(feed_result)
    end

    it 'labels the Botasaurus caller with the source purpose', :aggregate_failures do
      described_class.call(resolved_source)
      Html2rss::Web::Feeds::Cache.clear!
      described_class.call(Html2rss::Web::Feeds::Contracts::ResolvedSource.new(**resolved_source.to_h,
                                                                               purpose: 'create'))

      expect(Html2rss).to have_received(:feed_result)
        .with(hash_including(request: { botasaurus: { caller: 'refresh' } }), request_id: nil)
      expect(Html2rss).to have_received(:feed_result)
        .with(hash_including(request: { botasaurus: { caller: 'create' } }), request_id: nil)
    end

    it 'marks the result as ok' do
      expect(result.status).to eq(:ok)
    end

    it 'serves the last good copy to refreshes, not to creation, when the refetch fails with a server error',
       :aggregate_failures do
      now = Time.now
      described_class.call(resolved_source)
      allow(Time).to receive(:now).and_return(now + 901)
      allow(Html2rss).to receive(:feed_result).and_raise(Html2rss::FetchError.new('connection refused'))
      create = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(**resolved_source.to_h, purpose: 'create')

      expect(described_class.call(resolved_source).cache_status).to eq(:stale)
      expect(described_class.call(create).status).to eq(:error)
    end

    it "runs the caller's scrape with the config in place of core's, and caches its result", :aggregate_failures do
      own = instance_double(Html2rss::FeedResult, empty?: false, channel_title: nil)
      configs = []
      scraped = described_class.call(resolved_source) { |config| own.tap { configs << config } }
      cached = described_class.call(resolved_source) { raise 'ran again' }

      expect(configs).to eq([fetched(resolved_source)])
      expect([scraped.payload.feed, cached.payload.feed]).to all(be(own))
      expect(Html2rss).not_to have_received(:feed_result)
    end

    it 'preserves the source ttl' do
      expect(result.ttl_seconds).to eq(900)
    end

    it 'uses the canonical source cache key' do
      expect(result.cache_key).to eq('feed_result:example-feed:abc123')
    end

    it 'retains the normalized payload object' do
      expect(result.payload).to eq(expected_payload)
    end

    it 'prefers FeedResult#channel_title over metadata for site_title' do
      allow(feed_result).to receive(:channel_title).and_return('Channel From Scrape')

      expect(result.payload.site_title).to eq('Channel From Scrape')
    end

    it 'records last_result for directory-defaults static scrapes', :aggregate_failures do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_return(feed_result)

      described_class.call(resolved_source)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles'].state).to eq(:ok)
    end

    it 'does not refresh last_result on cache hits' do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_return(feed_result)
      described_class.call(resolved_source)
      first_at = Html2rss::Web::Feeds::LastResults['example.com/articles'].at

      travel = first_at + 60
      allow(Time).to receive(:now).and_return(travel)
      described_class.call(resolved_source)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles'].at).to eq(first_at)
    end

    it 'does not record when request params diverge from directory defaults' do
      custom = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
        **resolved_source.to_h,
        directory_defaults: { 'id' => 'default' },
        request_params: { 'id' => 'custom' }
      )
      allow(Html2rss).to receive(:feed_result).with(fetched(custom), request_id: nil).and_return(feed_result)

      described_class.call(custom)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles']).to eq(
        Html2rss::Web::Feeds::LastResult.unknown
      )
    end

    it 'marks only the repeated call as a cache hit' do
      miss = described_class.call(resolved_source)
      hit = described_class.call(resolved_source)

      expect(miss.cache_status).to eq(:miss)
      expect(hit.cache_status).to eq(:hit)
    end

    it 'reuses the cached result for repeated requests' do
      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).once
    end
  end

  context 'when the generated feed has no items' do
    let(:feed_result) { instance_double(Html2rss::FeedResult, empty?: true, channel_title: 'Page Title From Head') }

    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_return(feed_result)
    end

    it 'records empty last_result for directory-defaults scrapes' do
      described_class.call(resolved_source)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles']).to have_attributes(
        state: :empty,
        code: 'EXTRACTION_EMPTY'
      )
    end

    it 'marks the result as empty' do
      expect(result.status).to eq(:empty)
    end

    it 'sets feed_empty as the empty reason' do
      expect(result.empty_reason).to eq('feed_empty')
    end

    it 'attaches the extraction-empty Decision' do
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY)
    end

    it 'uses channel_title for empty scrape site_title' do
      expect(result.payload.site_title).to eq('Page Title From Head')
    end

    it 'falls back to the source url when channel_title and metadata are blank' do
      allow(feed_result).to receive(:channel_title).and_return('')
      allow(Html2rss::Url).to receive(:for_channel).and_return(nil)

      expect(result.payload.site_title).to eq('https://example.com/articles')
    end
  end

  context 'when generation fails' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_raise(StandardError,
                                                                                                         'boom')
    end

    it 'records error last_result even though errors are not Cache-retained' do
      described_class.call(resolved_source)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles'].state).to eq(:error)
    end

    it 'marks the result as an error' do
      expect(result.status).to eq(:error)
    end

    it 'exposes the internal Decision message to clients' do
      expect(result.client_message).to eq('Internal Server Error')
    end

    it 'retains the internal error details for observability' do
      expect(result.error_message).to eq('boom')
    end

    it 'drops the feed payload' do
      expect(result.payload).to be_nil
    end

    it 'classifies a scraper outage as SCRAPER_UNAVAILABLE' do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil)
                                              .and_raise(Html2rss::RequestService::BotasaurusConnectionFailed, 'down')

      result = described_class.call(resolved_source)

      expect(result.decision.code).to eq('SCRAPER_UNAVAILABLE')
    end

    it 'does not cache the failure result' do
      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).twice
    end
  end

  # @return [Html2rss::Web::Feeds::Contracts::RenderPayload]
  def expected_payload
    Html2rss::Web::Feeds::Contracts::RenderPayload.new(
      feed: feed_result,
      site_title: 'example.com: Articles',
      url: 'https://example.com/articles'
    )
  end

  context 'when pinning result contracts' do
    let(:feed_result) { instance_double(Html2rss::FeedResult, empty?: false, channel_title: nil) }

    def stub_feed_result(&)
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil, &)
    end

    it 'expires cached results after the source ttl', :aggregate_failures do
      now = Time.now
      allow(Time).to receive(:now).and_return(now)
      stub_feed_result.and_return(feed_result)
      described_class.call(resolved_source)
      allow(Time).to receive(:now).and_return(now + 899)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).once

      allow(Time).to receive(:now).and_return(now + 901)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).twice
    end

    it 'keeps the cache key and ttl on empty results', :aggregate_failures do
      stub_feed_result.and_return(instance_double(Html2rss::FeedResult, empty?: true, channel_title: nil))

      expect(result).to have_attributes(status: :empty, cache_key: 'feed_result:example-feed:abc123', ttl_seconds: 900)
    end

    it 'keeps the cache key, error class and diagnostics on failures', :aggregate_failures do
      stub_feed_result.and_raise(ArgumentError, 'boom')

      expect(result).to have_attributes(
        status: :error, cache_key: 'feed_result:example-feed:abc123', error_class: 'ArgumentError',
        error_message: 'boom', diagnostics: Html2rss::Web::ErrorClassifier::Diagnostics.empty, payload: nil,
        empty_reason: nil
      )
    end

    it 'renders client-error decisions as empty with payload, reason, error class and cache key', :aggregate_failures do
      stub_feed_result.and_raise(Html2rss::RequestService::BlockedSurfaceDetected, 'blocked')

      expect(result).to have_attributes(
        status: :empty, empty_reason: 'blocked_surface', error_class: 'Html2rss::RequestService::BlockedSurfaceDetected',
        cache_key: 'feed_result:example-feed:abc123', error_message: 'blocked'
      )
      expect(result.payload).to have_attributes(feed: nil, url: 'https://example.com/articles')
    end

    it 'treats decisions below status 500 as empty and 500 and above as errors', :aggregate_failures do
      stub_feed_result.and_raise(StandardError, 'x')
      [[499, :empty], [500, :error]].each do |status, expected|
        Html2rss::Web::Feeds::Cache.clear!
        decision = Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.with(status:)
        allow(Html2rss::Web::ErrorClassifier).to receive(:classify).and_return(decision)

        expect(described_class.call(resolved_source).status).to eq(expected)
      end
    end

    it 'does not record token sources even when directory params match', :aggregate_failures do
      stub_feed_result.and_return(feed_result)
      defaults = { 'id' => 'a' }
      token = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
        **resolved_source.to_h, source_kind: :token, directory_defaults: defaults, request_params: defaults
      )
      described_class.call(token)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles']).to eq(Html2rss::Web::Feeds::LastResult.unknown)
    end

    it 'records static sources whose params match non-empty directory defaults' do
      stub_feed_result.and_return(feed_result)
      static = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(
        **resolved_source.to_h, directory_defaults: { 'id' => 'a' }, request_params: { 'id' => 'a' }
      )
      described_class.call(static)

      expect(Html2rss::Web::Feeds::LastResults['example.com/articles'].state).to eq(:ok)
    end

    it 'falls back to the raw url when it cannot be parsed', :aggregate_failures do
      source = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(**resolved_source.to_h, url: 'not a url')
      allow(feed_result).to receive(:channel_title).and_return(nil)
      allow(Html2rss).to receive(:feed_result).with(fetched(source), request_id: nil).and_return(feed_result)

      expect(described_class.call(source).payload.site_title).to eq('not a url')
    end

    it 'derives the site title from the url when the feed has no channel title' do
      allow(feed_result).to receive(:channel_title).and_return(nil)
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_return(feed_result)

      expect(described_class.call(resolved_source).payload.site_title).to eq('example.com: Articles')
    end

    it 'stringifies a non-string source url for the fallback site title', :aggregate_failures do
      url = Html2rss::Url.for_channel('https://example.com/articles')
      source = Html2rss::Web::Feeds::Contracts::ResolvedSource.new(**resolved_source.to_h, url:)
      allow(Html2rss::Url).to receive(:for_channel).with(url).and_return(nil)
      allow(Html2rss).to receive(:feed_result).with(fetched(source), request_id: nil).and_return(feed_result)

      title = described_class.call(source).payload.site_title

      expect(title).to be_a(String)
      expect(title).to eq(url.to_s)
    end
  end

  context 'when auto fallback exhausts without feed items' do
    let(:exhausted_attempts) do
      [
        { strategy: :default, items_count: 0, error_class: nil },
        { strategy: :botasaurus, items_count: 0, error_class: nil }
      ]
    end

    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_raise(
        Html2rss::NoItemsError.new(attempts: exhausted_attempts)
      )
    end

    it 'maps the result to empty extraction instead of a server failure', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.empty_reason).to eq('content_extraction_empty')
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY)
      expect(result.error_message).to include('No feed items extracted after auto fallback')
      expect(result.diagnostics.strategy_attempts).to eq(exhausted_attempts)
      expect(result.payload).to have_attributes(
        url: 'https://example.com/articles',
        site_title: 'example.com: Articles'
      )
    end

    it 'caches the empty result' do
      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).once
    end

    it 'maps NoItemsError nested in Exception#cause to empty extraction', :aggregate_failures do
      root = Html2rss::NoItemsError.new(
        attempts: [{ strategy: :default, items_count: 0, error_class: nil }]
      )
      wrapper = StandardError.new('strategy failed')
      allow(wrapper).to receive(:cause).and_return(root)
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_raise(wrapper)

      expect(result.status).to eq(:empty)
      expect(result.empty_reason).to eq('content_extraction_empty')
      expect(result.diagnostics.strategy_attempts).to eq([{ strategy: :default, items_count: 0, error_class: nil }])
    end
  end

  context 'when a classified decision is not cacheable' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil)
                                              .and_raise(StandardError, 'classified boom')
      allow(Html2rss::Web::ErrorClassifier).to receive(:classify).and_return(
        Html2rss::Web::ErrorClassifier::Decision.new(
          status: 422,
          code: 'NON_CACHEABLE',
          message: 'classified but not cacheable',
          kind: 'input',
          cacheable: false,
          retryable: false,
          next_action: 'correct_input',
          retry_action: 'none'
        )
      )
    end

    it 'keeps body status empty while skipping the cache write', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.decision.code).to eq('NON_CACHEABLE')
      expect(result.decision.cacheable).to be(false)
      expect(result.empty_reason).to eq('content_extraction_empty')
      expect(result.diagnostics).to eq(Html2rss::Web::ErrorClassifier::Diagnostics.empty)

      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).exactly(3).times
    end
  end

  context 'when NoItemsError reports an app_shell surface' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_raise(
        Html2rss::NoItemsError.new(
          attempts: [{ strategy: :default, items_count: 0, error_class: nil }],
          surface_category: :app_shell
        )
      )
    end

    it 'returns empty EXTRACTION_EMPTY that is not cache-written', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
      expect(result.diagnostics.surface_category).to eq(:app_shell)

      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).exactly(3).times
    end
  end

  context 'when a blocked surface is classified as cacheable empty' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil)
                                              .and_raise(Html2rss::RequestService::BlockedSurfaceDetected, 'blocked')
    end

    it 'maps empty_reason to blocked_surface', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.empty_reason).to eq('blocked_surface')
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE)
      expect(result.cacheable?).to be(true)

      described_class.call(resolved_source)
      described_class.call(resolved_source)

      expect(Html2rss).to have_received(:feed_result).once
    end
  end

  context 'when RequestTimedOut carries attempt diagnostics' do
    let(:attempts) do
      [{ strategy: :default, error_class: 'Html2rss::RequestService::RequestTimedOut', elapsed_ms: 500 }]
    end

    before do
      error = Html2rss::RequestService::RequestTimedOut.new('timed out', timeout_phase: 'work')
      error.attempts = attempts
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil).and_raise(error)
    end

    it 'preserves strategy_attempts on the error RenderResult', :aggregate_failures do
      expect(result.status).to eq(:error)
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::GATEWAY_TIMEOUT)
      expect(result.diagnostics.strategy_attempts).to eq(attempts)
    end
  end

  context 'when private network access is forbidden' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil)
                                              .and_raise(Html2rss::RequestService::PrivateNetworkDenied, 'private')
    end

    it 'maps empty_reason to forbidden', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.empty_reason).to eq('forbidden')
      expect(result.decision).to eq(Html2rss::Web::ErrorClassifier::Decisions::PRIVATE_NETWORK_DENIED)
    end
  end

  context 'when the gem rejects an invalid option' do
    before do
      allow(Html2rss).to receive(:feed_result).with(fetched(resolved_source), request_id: nil)
                                              .and_raise(Html2rss::InvalidOption, 'limit must be an Integer')
    end

    it 'maps empty_reason to invalid_input and keeps the gem message', :aggregate_failures do
      expect(result.status).to eq(:empty)
      expect(result.empty_reason).to eq('invalid_input')
      expect(result.decision).to have_attributes(status: 400, message: 'limit must be an Integer')
    end
  end
end
