# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::Cache do
  attr_writer :fetch_calls

  let(:result) do
    Html2rss::Web::Feeds::Contracts::RenderResult.new(
      status: :ok,
      payload: Html2rss::Web::Feeds::Contracts::RenderPayload.new(
        feed: Object.new,
        site_title: 'Example',
        url: 'https://example.com'
      ),
      ttl_seconds: 60,
      cache_key: 'feed_result:test',
      error_message: nil,
      empty_reason: nil
    )
  end

  before do
    described_class.clear!
  end

  it 'returns the cached result on repeated reads for the same key', :aggregate_failures do
    miss, hit = read_same_key_twice

    expect(miss).to eq(result)
    expect(hit).to eq(result.with(cache_status: :hit))
  end

  it 'rebuilds after the cache is cleared' do
    fetch_with_counter
    described_class.clear!(reason: 'spec')

    expect { fetch_with_counter }.to change { fetch_calls }.from(1).to(2)
  end

  it 'coalesces concurrent in-flight reads for the same key to a single computation' do
    results, calls = run_concurrent_fetches('feed_result:concurrent_test', 5)

    expect(results).to contain_exactly(result, *([result.with(cache_status: :coalesced)] * 4))
    expect(calls).to eq(1)
  end

  it 'propagates cancellation and cleans in-flight entry when the leader is stopped',
     :aggregate_failures do # rubocop:disable RSpec/ExampleLength
    waiter_error = nil

    Async do |task|
      task.async do
        described_class.fetch('feed_result:stopped_test', ttl_seconds: 60) do
          sleep 5
          result
        end
      end
      task.yield
      waiter = task.async do
        described_class.fetch('feed_result:stopped_test', ttl_seconds: 60) { result }
      rescue Exception => error # rubocop:disable Lint/RescueException
        waiter_error = error
      end
      task.children.first.stop
      waiter.wait
    end

    expect(waiter_error).to be_a(Exception)
    expect(described_class.const_get(:IN_FLIGHT)).to be_empty
  end

  describe '.seconds_from_minutes' do
    it 'converts positive minute values to seconds', :aggregate_failures do
      expect(described_class.seconds_from_minutes(5)).to eq(300)
      expect(described_class.seconds_from_minutes('10')).to eq(600)
    end

    it 'falls back to default for nil or non-positive values', :aggregate_failures do
      expect(described_class.seconds_from_minutes(nil)).to eq(3600)
      expect(described_class.seconds_from_minutes(0)).to eq(3600)
      expect(described_class.seconds_from_minutes(-5)).to eq(3600)
      expect(described_class.seconds_from_minutes('invalid', default: 300)).to eq(300)
    end
  end

  describe '.fetch (freshness and ttl)' do
    let(:now) { Time.now.utc }

    before { allow(Time).to receive(:now).and_return(now) }

    def fetch_at(time, key: 'k', ttl: 60)
      allow(Time).to receive(:now).and_return(time)
      calls = 0
      value = described_class.fetch(key, ttl_seconds: ttl) { (calls += 1) && result }
      [value, calls]
    end

    it 'marks only cached reads as cache hits', :aggregate_failures do
      miss, = fetch_at(now)
      hit, = fetch_at(now)

      expect(miss.cache_status).to eq(:miss)
      expect(hit.cache_status).to eq(:hit)
    end

    it 'is fresh strictly before expires_at and stale at it', :aggregate_failures do
      fetch_at(now)

      expect(fetch_at(now + 59).last).to eq(0)
      expect(fetch_at(now + 60).last).to eq(1)
    end

    it 'falls back to the default ttl for blank or non-positive ttls', :aggregate_failures do
      [nil, 0, -5, 'x'].each_with_index do |ttl, i|
        fetch_at(now, key: "k#{i}", ttl:)
        expect(fetch_at(now + 3599, key: "k#{i}", ttl:).last).to eq(0)
        expect(fetch_at(now + 3600, key: "k#{i}", ttl:).last).to eq(1)
      end
    end

    it 'parses ttl strings leniently' do
      expect(described_class.send(:normalize_ttl, '08')).to eq(8)
    end

    it 'accepts numeric-string ttls' do
      fetch_at(now, ttl: '30')

      expect(fetch_at(now + 30, ttl: '30').last).to eq(1)
    end

    it 'emits a write event with a 12-character key hash', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:emit)
      fetch_at(now, key: 'abc')

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'cache.lifecycle', outcome: 'success', level: :info,
        details: { component: 'feeds_cache', event: 'write', key_hash: Digest::SHA256.hexdigest('abc')[0..11] }
      )
    end
  end

  describe '.fetch (cacheable)' do
    let(:uncacheable) do
      result.with(status: :error, decision: Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR)
    end

    it 'does not cache results that are not cacheable', :aggregate_failures do
      2.times do
        described_class.fetch('k', ttl_seconds: 60) do
          self.fetch_calls += 1
          uncacheable
        end
      end

      expect(fetch_calls).to eq(2)
      expect(described_class.const_get(:ENTRIES)).to be_empty
    end

    it 'caches cacheable results' do
      described_class.fetch('k', ttl_seconds: 60) { result }

      expect(described_class.const_get(:ENTRIES)).to have_key('k')
    end
  end

  describe '.fetch (failures and coalescing)' do
    it 'propagates errors, caches nothing and clears the in-flight slot', :aggregate_failures do
      expect { described_class.fetch('k', ttl_seconds: 60) { raise ArgumentError, 'boom' } }
        .to raise_error(ArgumentError, 'boom')
      expect(described_class.const_get(:ENTRIES)).to be_empty
      expect(described_class.const_get(:IN_FLIGHT)).to be_empty
    end

    # rubocop:disable-next RSpec/ExampleLength
    it 'shares the leader error with coalesced waiters', :aggregate_failures do
      errors = []
      Async do |task|
        Array.new(2) do
          task.async do
            described_class.fetch('k', ttl_seconds: 60) do
              sleep 0.05
              raise ArgumentError, 'boom'
            end
          rescue ArgumentError => error
            errors << error.message
          end
        end.each(&:wait)
      end

      expect(errors).to eq(%w[boom boom])
    end

    it 'marks the leader result as coalesced for each waiter, which did not run the fetch', :aggregate_failures do
      results, calls = run_concurrent_fetches('k', 3)

      expect(calls).to eq(1)
      expect(results.map(&:cache_status).tally).to eq(miss: 1, coalesced: 2)
    end

    it 'lets a waiter that arrives after completion read the finished job', :aggregate_failures do
      job = described_class.const_get(:InFlight).new
      job.success!(:done)
      failed = described_class.const_get(:InFlight).new
      failed.failure!(ArgumentError.new('late'))

      expect(job.wait).to eq(:done)
      expect { failed.wait }.to raise_error(ArgumentError, 'late')
    end
  end

  describe '.fetch (stale if error)' do
    let(:now) { Time.utc(2026, 8, 29, 12) }
    let(:server_error) do
      result.with(status: :error, decision: Html2rss::Web::ErrorClassifier::Decisions::UPSTREAM_UNREACHABLE)
    end
    let(:client_error) do
      result.with(status: :empty, decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
    end

    before do
      allow(Time).to receive(:now).and_return(now)
      described_class.fetch('k', ttl_seconds: 60) { result }
    end

    def refetch_at(time, refetch)
      allow(Time).to receive(:now).and_return(time)
      described_class.fetch('k', ttl_seconds: 60, stale_if_error: true) { refetch }
    end

    it 'serves the last good copy as stale until one ttl after expiry', :aggregate_failures do
      expect(refetch_at(now + 60, server_error)).to eq(result.with(cache_status: :stale))
      expect(refetch_at(now + 119, server_error).cache_status).to eq(:stale)
      expect(refetch_at(now + 120, server_error)).to eq(server_error)
    end

    it 'keeps the entry untouched, so the window does not slide' do
      refetch_at(now + 60, server_error)

      expect(described_class.const_get(:ENTRIES)['k'].stale_until).to eq(now + 120)
    end

    it 'returns the error to callers that do not allow stale' do
      allow(Time).to receive(:now).and_return(now + 60)

      expect(described_class.fetch('k', ttl_seconds: 60) { server_error }).to eq(server_error)
    end

    it 'does not stand in for client errors' do
      expect(refetch_at(now + 60, client_error)).to eq(client_error)
    end

    it 'never serves a cached non-ok entry as stale' do
      described_class.clear!
      empty = client_error.with(decision: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY)
      described_class.fetch('k', ttl_seconds: 60) { empty }

      expect(refetch_at(now + 60, server_error)).to eq(server_error)
    end

    it 'emits a warn event naming the failed refetch', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:emit)
      refetch_at(now + 60, server_error)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'cache.lifecycle', outcome: 'success', level: :warn,
        details: { component: 'feeds_cache', event: 'stale_served', key_hash: Digest::SHA256.hexdigest('k')[0..11],
                   error_code: 'UPSTREAM_UNREACHABLE' }
      )
    end

    # rubocop:disable-next RSpec/ExampleLength
    it 'lets each coalesced caller apply its own stale_if_error', :aggregate_failures do
      allow(Time).to receive(:now).and_return(now + 60)
      served = {}
      Async do |task|
        [true, false].map do |stale_if_error|
          task.async do
            served[stale_if_error] = described_class.fetch('k', ttl_seconds: 60, stale_if_error:) do
              sleep 0.05
              server_error
            end
          end
        end.each(&:wait)
      end

      expect(served[true].cache_status).to eq(:stale)
      expect(served[false]).to eq(server_error.with(cache_status: :coalesced))
    end
  end

  describe '.clear!' do
    it 'empties entries and in-flight jobs, emits a reload event and returns nil', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:emit)
      fetch_with_counter

      expect(described_class.clear!(reason: 'spec')).to be_nil
      expect(described_class.const_get(:ENTRIES)).to be_empty
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'cache.lifecycle', outcome: 'success', level: :info,
        details: { component: 'feeds_cache', event: 'clear', reason: 'spec' }
      )
    end

    it 'drops pending in-flight jobs and returns nil without stubbed observability', :aggregate_failures do
      described_class.const_get(:IN_FLIGHT)['pending'] = described_class.const_get(:InFlight).new

      expect(described_class.clear!).to be_nil
      expect(described_class.const_get(:IN_FLIGHT)).to be_empty
    end

    it 'defaults the reason to manual' do
      allow(Html2rss::Web::Observability).to receive(:emit)
      described_class.clear!

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        hash_including(details: hash_including(reason: 'manual'))
      )
    end
  end

  describe 'pruning' do
    let(:now) { Time.now.utc }

    before do
      allow(Html2rss::Web::Flags).to receive(:feeds_cache_max_size).and_return(10)
      allow(Time).to receive(:now).and_return(now)
    end

    def fill(count, ttl: 100)
      count.times { |i| described_class.fetch("k#{i}", ttl_seconds: ttl + i) { result } }
    end

    def keys = described_class.const_get(:ENTRIES).keys

    it 'does not prune below the max size', :aggregate_failures do
      fill(9)
      described_class.fetch('extra', ttl_seconds: 1) { result }

      expect(keys.size).to eq(10)
    end

    it 'prunes expired entries first and keeps the rest when that is enough', :aggregate_failures do
      fill(10, ttl: 10)
      allow(Time).to receive(:now).and_return(now + 10)
      described_class.fetch('fresh', ttl_seconds: 100) { result }

      expect(keys).to eq(%w[k1 k2 k3 k4 k5 k6 k7 k8 k9 fresh])
    end

    it 'evicts the soonest-expiring entries down to 90% of max when still full', :aggregate_failures do
      fill(10)
      described_class.fetch('extra', ttl_seconds: 1000) { result }

      expect(keys.size).to eq(10)
      expect(keys).not_to include('k0')
      expect(keys).to include('extra', 'k9')
    end
  end

  describe 'Cache::InFlight#wait' do
    let(:job) { described_class.const_get(:InFlight).new }

    it 'blocks until another fiber completes the job with a result' do
      value = Async do |task|
        waiter = task.async { job.wait }
        job.success!(:done)
        waiter.wait
      end.wait

      expect(value).to eq(:done)
    end

    it 'blocks until another fiber fails the job, then raises the error' do
      raised = Async do |task|
        waiter = task.async do
          job.wait
        rescue ArgumentError => error
          error.message
        end
        job.failure!(ArgumentError.new('boom'))
        waiter.wait
      end.wait

      expect(raised).to eq('boom')
    end

    it 'returns immediately for completed jobs without a reactor', :aggregate_failures do
      job.success!(nil)

      expect(job.wait).to be_nil
    end
  end

  describe 'private pruning helpers' do
    let(:now) { Time.utc(2026, 8, 29, 12) }
    let(:entries) { described_class.const_get(:ENTRIES) }

    before do
      allow(Time).to receive(:now).and_return(now)
      allow(Html2rss::Web::Flags).to receive(:feeds_cache_max_size).and_return(10)
    end

    def put(key, expires_at, stale_until: expires_at)
      entries[key] = described_class::Entry.new(result:, expires_at:, stale_until:)
    end

    def put_fresh(count)
      count.times { |i| put("f#{i}", now + 100 + i) }
    end

    describe '.entries_by_expiration' do
      it 'lists key/entry pairs ordered by soonest expiry', :aggregate_failures do
        put('late', now + 30)
        put('soon', now + 10)
        put('mid', now + 20)

        pairs = described_class.send(:entries_by_expiration)

        expect(pairs.map(&:first)).to eq(%w[soon mid late])
        expect(pairs.first.last).to be_a(described_class::Entry)
      end
    end

    describe '.prune_expired' do
      it 'deletes entries whose stale window ended at or before now and keeps later ones', :aggregate_failures do
        put('past', now - 1)
        put('exact', now)
        put('future', now + 1)
        put('stale', now - 10, stale_until: now + 1)

        described_class.send(:prune_expired)

        expect(entries.keys).to eq(%w[future stale])
      end
    end

    describe '.prune_excess' do
      it 'evicts the soonest-expiring entries down to 90% of max', :aggregate_failures do
        put_fresh(11)

        described_class.send(:prune_excess, 11)

        expect(entries.keys).to eq((2..10).map { "f#{it}" })
      end

      it 'evicts nothing at or below 90% of max', :aggregate_failures do
        put_fresh(9)
        described_class.send(:prune_excess, 10)

        expect(entries.size).to eq(9)

        entries.clear
        put_fresh(5)
        described_class.send(:prune_excess, 10)

        expect(entries.size).to eq(5)
      end
    end

    describe '.prune_if_needed' do
      it 'leaves everything alone below the max size', :aggregate_failures do
        put_fresh(8)
        put('stale', now - 1)

        described_class.send(:prune_if_needed)

        expect(entries.size).to eq(9)
      end

      it 'only drops expired entries when that makes room', :aggregate_failures do
        allow(Html2rss::Web::Flags).to receive(:feeds_cache_max_size).and_return(20)
        put_fresh(19)
        put('stale', now - 1)

        described_class.send(:prune_if_needed)

        expect(entries.size).to eq(19)
        expect(entries).not_to have_key('stale')
      end

      it 'evicts down to 90% when still at max after dropping expired entries', :aggregate_failures do
        put_fresh(10)

        described_class.send(:prune_if_needed)

        expect(entries.size).to eq(9)
        expect(entries).not_to have_key('f0')
      end

      it 'also prunes when the cache already exceeds max', :aggregate_failures do
        put_fresh(12)

        described_class.send(:prune_if_needed)

        expect(entries.size).to eq(9)
      end
    end
  end

  private

  # @return [Array<Html2rss::Web::Feeds::Contracts::RenderResult>]
  def read_same_key_twice
    [fetch_with_counter, fetch_with_counter]
  end

  # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
  def fetch_with_counter
    described_class.fetch('feed_result:test', ttl_seconds: 60) do
      self.fetch_calls += 1
      result
    end
  end

  # @return [Integer]
  def fetch_calls
    @fetch_calls ||= 0
  end

  def run_concurrent_fetches(key, concurrency) # rubocop:disable Metrics/MethodLength
    calls = 0
    results = []
    Async do |task|
      Array.new(concurrency) do
        task.async do
          results << described_class.fetch(key, ttl_seconds: 60) do
            calls += 1
            sleep 0.05
            result
          end
        end
      end.each(&:wait)
    end
    [results, calls]
  end
end
