# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::RequestContext do
  let(:context) do
    described_class::Context.new(
      request_id: 'req-1', path: '/api/v1/health', http_method: 'GET', route_group: 'health',
      actor: nil, strategy: 'default', started_at: '2026-01-02T03:04:05Z', monotonic_start: 100.0
    )
  end

  after { described_class.clear! }

  describe '.set! and .current' do
    it 'stores the context for the current fiber and returns it', :aggregate_failures do
      expect(described_class.set!(context)).to equal(context)
      expect(described_class.current).to equal(context)
    end

    it 'is nil without a context' do
      expect(described_class.current).to be_nil
    end
  end

  describe '.request_id' do
    it 'returns the current request id, nil without a context', :aggregate_failures do
      expect(described_class.request_id).to be_nil

      described_class.set!(context)
      expect(described_class.request_id).to eq('req-1')
    end
  end

  describe '.clear!' do
    it 'removes the context and returns nil', :aggregate_failures do
      described_class.set!(context)

      expect(described_class.clear!).to be_nil
      expect(described_class.current).to be_nil
    end
  end

  describe '.context_hash' do
    it 'maps every field except the monotonic start to its wire key' do
      expect(described_class.context_hash(context)).to eq(
        request_id: 'req-1', path: '/api/v1/health', method: 'GET', route_group: 'health',
        actor: nil, strategy: 'default', started_at: '2026-01-02T03:04:05Z'
      )
    end

    it 'maps the actor when present' do
      expect(described_class.context_hash(context.with(actor: 'alice'))).to include(actor: 'alice')
    end

    it 'keeps nil values and key order', :aggregate_failures do
      hash = described_class.context_hash(context)

      expect(hash).to have_key(:actor)
      expect(hash.keys).to eq(%i[request_id path method route_group actor strategy started_at])
    end
  end

  describe '.current_h' do
    it 'is empty without a context' do
      expect(described_class.current_h).to eq({})
    end

    it 'omits nil values', :aggregate_failures do
      described_class.set!(context)

      expect(described_class.current_h).to eq(
        request_id: 'req-1', path: '/api/v1/health', method: 'GET', route_group: 'health',
        strategy: 'default', started_at: '2026-01-02T03:04:05Z'
      )
    end

    it 'includes every present field' do
      described_class.set!(context.with(actor: 'alice'))

      expect(described_class.current_h).to include(actor: 'alice')
    end
  end

  describe '.elapsed_ms' do
    it 'is nil outside a request' do
      expect(described_class.elapsed_ms).to be_nil
    end

    it 'is nil when the context has no monotonic start' do
      described_class.set!(context.with(monotonic_start: nil))

      expect(described_class.elapsed_ms).to be_nil
    end

    it 'reports whole milliseconds since the monotonic start', :aggregate_failures do
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(102.0123)
      described_class.set!(context)

      expect(described_class.elapsed_ms).to eq(2012)
      expect(described_class.elapsed_ms).to be_an(Integer)
    end

    it 'rounds to the nearest millisecond' do
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(100.0019)
      described_class.set!(context)

      expect(described_class.elapsed_ms).to eq(2)
    end
  end
end
