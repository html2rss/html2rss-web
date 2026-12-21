# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Observability do
  before { allow(Html2rss::Web::LogEvent).to receive(:emit) }

  describe '.emit' do
    it 'forwards a versioned payload and level to LogEvent', :aggregate_failures do
      described_class.emit(event_name: 'a.b', outcome: 'success', details: { x: 1 }, level: :warn)

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :warn,
        payload: { event_name: 'a.b', schema_version: '1.0', outcome: 'success', details: { x: 1 } }
      )
    end

    it 'defaults to info level and empty details', :aggregate_failures do
      described_class.emit(event_name: 'a.b', outcome: 'success')

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :info,
        payload: { event_name: 'a.b', schema_version: '1.0', outcome: 'success', details: {} }
      )
    end
  end

  describe '.failure_level' do
    it 'warns below 500 and errors from 500', :aggregate_failures do
      expect(described_class.failure_level(404)).to eq(:warn)
      expect(described_class.failure_level(499)).to eq(:warn)
      expect(described_class.failure_level(500)).to eq(:error)
      expect(described_class.failure_level(503)).to eq(:error)
    end
  end

  describe '.success' do
    it 'emits an info success event with details' do
      described_class.success('a.b', { x: 1 })

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :info, payload: hash_including(event_name: 'a.b', outcome: 'success', details: { x: 1 })
      )
    end

    it 'defaults details to an empty hash' do
      described_class.success('a.b')

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :info, payload: hash_including(outcome: 'success', details: {})
      )
    end
  end

  describe '.failure' do
    it 'emits an error failure event with details' do
      described_class.failure('a.b', { x: 1 })

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :error, payload: hash_including(event_name: 'a.b', outcome: 'failure', details: { x: 1 })
      )
    end

    it 'defaults details to an empty hash' do
      described_class.failure('a.b')

      expect(Html2rss::Web::LogEvent).to have_received(:emit).with(
        level: :error, payload: hash_including(outcome: 'failure', details: {})
      )
    end
  end
end
