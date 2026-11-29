# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::Configs do
  let(:rows) { [catalog_row('a/one'), catalog_row('b/two')] }
  let(:index) { instance_double(Html2rss::Web::Registry::Index, catalog_rows: rows) }

  def catalog_row(id)
    {
      id:, path: "/#{id}.rss", source: 'registry', registry: 'official',
      directory: { title: id }, channel: { url: "https://#{id}" }, parameters: { schema: {}, defaults: {} }
    }
  end

  before do
    allow(Html2rss::Web::Registry::Index).to receive(:current).and_return(index)
    allow(Html2rss::Web::Catalog::Starters).to receive(:pick).and_return(%w[a/one])
    allow(Html2rss::Web::Observability).to receive(:emit)
    Html2rss::Web::Feeds::LastResults.clear!
  end

  describe '.index' do
    it 'wraps wire entries with total, catalog version and starters', :aggregate_failures do
      payload = described_class.index(nil)

      expect(payload.dig(:data, :configs).map { |entry| entry.fetch(:id) }).to eq(%w[a/one b/two])
      expect(payload.dig(:data, :configs).first).to include(
        source: 'registry', registry: 'official', last_result: { state: 'unknown', code: nil, at: nil }
      )
      expect(payload[:meta]).to eq(total: 2, catalog_version: 2, starters: %w[a/one])
      expect(Html2rss::Web::Catalog::Starters).to have_received(:pick)
        .with(all(be_a(Html2rss::Web::Catalog::Entry)))
    end

    it 'emits a success event with the entry count and rounded duration', :aggregate_failures do
      clock = [10.0, 10.0123]
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { clock.shift }
      described_class.index(nil)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'catalog.build', outcome: 'success', details: { count: 2, duration_ms: 12 }, level: :info
      )
    end

    it 'emits a warn failure event and re-raises a missing directory title', :aggregate_failures do
      error = Html2rss::Registry::CatalogBuilder::MissingDirectoryTitle.new('no title')
      allow(index).to receive(:catalog_rows).and_raise(error)

      expect { described_class.index(nil) }.to raise_error(error)
      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'catalog.build', outcome: 'failure', level: :warn, details: { reason: 'no title' }
      )
    end

    it 'does not swallow other errors' do
      allow(index).to receive(:catalog_rows).and_raise(ArgumentError, 'x')

      expect { described_class.index(nil) }.to raise_error(ArgumentError)
    end
  end
end
