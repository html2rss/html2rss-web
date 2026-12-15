# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::GeneratorInput do
  let(:url) { 'https://example.com/feed' }

  before do
    allow(Html2rss::Web::LocalConfig).to receive(:global)
      .and_return({ headers: { 'User-Agent' => 'html2rss-web' }, stylesheets: [], ignored: true })
  end

  describe '.with_caller' do
    it 'sets request.botasaurus.caller beside existing request options', :aggregate_failures do
      config = { strategy: :auto, request: { botasaurus: { headless: true }, max_requests: 3 } }

      expect(described_class.with_caller(config, 'create')).to eq(
        strategy: :auto, request: { botasaurus: { headless: true, caller: 'create' }, max_requests: 3 }
      )
      expect(config.dig(:request, :botasaurus)).not_to have_key(:caller)
    end

    it 'adds the request section when the config has none' do
      expect(described_class.with_caller({ strategy: :auto }, 'refresh'))
        .to eq(strategy: :auto, request: { botasaurus: { caller: 'refresh' } })
    end

    it 'passes core validation under every strategy' do
      %i[auto default botasaurus].each do |strategy|
        config = described_class.with_caller({ strategy:, channel: { url: }, auto_source: {} }, 'create')

        expect(Html2rss::Config::Validator.new.call(config)).to be_success
      end
    end
  end

  describe '.for_token' do
    it 'keeps auto_source without selectors', :aggregate_failures do
      config = described_class.for_token(url:, strategy: 'default')

      expect(config).to eq(
        headers: { 'User-Agent' => 'html2rss-web' }, stylesheets: [],
        channel: { url: }, strategy: :default, auto_source: {}
      )
    end

    it 'replaces auto_source with the signed selectors', :aggregate_failures do
      selectors = { items: { selector: 'article' } }
      config = described_class.for_token(url:, selectors:)

      expect(config).to include(selectors:)
      expect(config).not_to have_key(:auto_source)
    end

    it 'merges signed options into the auto-source config', :aggregate_failures do
      options = { filters: { exclude: [{ field: 'url', contains: '/ads/' }] },
                  auto_source: { cleanup: { keep_sponsored: true } },
                  channel: { language: 'de', time_zone: 'Europe/Berlin' } }
      config = described_class.for_token(url:, strategy: 'default', options:)

      expect(config).to include(filters: options[:filters], auto_source: options[:auto_source],
                                channel: { language: 'de', time_zone: 'Europe/Berlin', url: })
    end

    it 'keeps the bound channel URL over a signed channel option' do
      config = described_class.for_token(url:, options: { channel: { url: 'https://evil.test/' } })

      expect(config[:channel]).to eq(url:)
    end

    it 'merges filters and channel options beside selectors', :aggregate_failures do
      selectors = { items: { selector: 'article' } }
      config = described_class.for_token(url:, selectors:,
                                         options: { filters: { exclude: [] }, channel: { language: 'en' } })

      expect(config).to include(selectors:, filters: { exclude: [] }, channel: { language: 'en', url: })
      expect(config).not_to have_key(:auto_source)
    end

    it 'resolves nil and blank strategies to the configured default' do
      allow(Html2rss::Config).to receive(:default_strategy_name).and_return(:faraday)

      expect([nil, ' '].map { described_class.for_token(url:, strategy: it)[:strategy] }).to eq(%i[faraday faraday])
    end

    it 'trims surrounding whitespace from explicit strategies' do
      expect(described_class.for_token(url:, strategy: ' faraday ')[:strategy]).to eq(:faraday)
    end

    it 'accepts the configured default even when it is not a registered strategy' do
      allow(Html2rss::Config).to receive(:default_strategy_name).and_return(:legacy)

      expect(described_class.for_token(url:, strategy: 'legacy')[:strategy]).to eq(:legacy)
    end

    it 'rejects unsupported strategies' do
      expect { described_class.for_token(url:, strategy: 'nope') }
        .to raise_error(Html2rss::Web::BadRequestError, 'Unsupported strategy')
    end
  end
end
