# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::CustomizeSchema do
  describe '.migrate' do
    let(:selectors) { { items: { selector: 'article' } } }
    let(:options) { { channel: { language: 'de' } } }

    it 'passes the current version through unchanged' do
      expect(described_class.migrate(version: 2, selectors:, options:)).to eq(selectors:, options:)
    end

    it 'mints version 2' do
      expect(described_class::VERSION).to eq(2)
    end

    it 'ignores the version when the token carries no claims' do
      expect(described_class.migrate(version: nil, selectors: nil, options: nil)).to eq(selectors: nil, options: nil)
    end

    it 'keeps version-1 tokens without selectors working' do
      expect(described_class.migrate(version: 1, selectors: nil, options:)).to eq(selectors: nil, options:)
    end

    it 'rejects version-1 tokens that carry selectors with a recreate-this-feed error', :aggregate_failures do
      [options, nil].each do |opts|
        expect { described_class.migrate(version: 1, selectors:, options: opts) }
          .to raise_error(Html2rss::Web::FeedRecreateRequiredError, /Recreate this feed/)
      end
    end

    it 'rejects claims with a missing or unknown version', :aggregate_failures do
      [nil, 0, 3].each do |version|
        [{ selectors:, options: nil }, { selectors: nil, options: }].each do |claims|
          expect { described_class.migrate(version:, **claims) }
            .to raise_error(Html2rss::Web::BadRequestError, 'Unsupported customize version')
        end
      end
    end
  end
end
