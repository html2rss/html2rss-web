# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::RefineOptionsDocument do
  let(:options) do
    {
      'filters' => { 'exclude' => [{ 'field' => 'title', 'contains' => 'Anzeige' }] },
      'auto_source' => { 'cleanup' => { 'keep_sponsored' => true } },
      'channel' => { 'language' => 'de', 'time_zone' => 'Europe/Berlin' }
    }
  end
  let(:selectors) { { items: { selector: 'article' } } }

  def rejection(raw, selectors: nil)
    described_class.parse(raw, selectors:)
  rescue Html2rss::Web::BadRequestError => error
    error.message
  end

  describe '.parse' do
    it 'treats nil and an empty object as no options', :aggregate_failures do
      expect(described_class.parse(nil)).to be_nil
      expect(described_class.parse({})).to be_nil
    end

    it 'returns the allow-listed options with symbol keys' do
      expect(described_class.parse(options)).to eq(
        filters: { exclude: [{ field: 'title', contains: 'Anzeige' }] },
        auto_source: { cleanup: { keep_sponsored: true } },
        channel: { language: 'de', time_zone: 'Europe/Berlin' }
      )
    end

    it 'accepts a lone filter and a disabled sponsored switch', :aggregate_failures do
      filters = { 'filters' => { 'exclude' => [{ 'field' => 'url', 'contains' => '/ads/' }] } }

      expect(described_class.parse(filters)).to eq(filters: { exclude: [{ field: 'url', contains: '/ads/' }] })
      expect(described_class.parse({ 'auto_source' => { 'cleanup' => { 'keep_sponsored' => false } } }))
        .to eq(auto_source: { cleanup: { keep_sponsored: false } })
    end

    it 'accepts filters and channel options beside selectors' do
      raw = options.except('auto_source')

      expect(described_class.parse(raw, selectors:)).to eq(described_class.parse(raw))
    end

    it 'rejects auto_source options beside selectors' do
      expect(rejection(options, selectors:)).to eq('auto_source options require automatic extraction')
    end

    it 'rejects keys outside the allow-list at every level', :aggregate_failures do
      expect(rejection({ 'headers' => {} })).to eq('Unknown refine option: options.headers')
      expect(rejection({ 'channel' => { 'url' => 'https://evil.test/' } }))
        .to eq('Unknown refine option: options.channel.url')
      expect(rejection({ 'channel' => { 'title' => 'x' } })).to eq('Unknown refine option: options.channel.title')
      expect(rejection({ 'auto_source' => { 'scraper' => {} } }))
        .to eq('Unknown refine option: options.auto_source.scraper')
      expect(rejection({ 'filters' => { 'exclude' => [{ 'field' => 'url', 'contains' => 'x', 'regex' => 'y' }] } }))
        .to eq('Unknown refine option: options.filters.exclude[].regex')
    end

    it 'rejects wrongly shaped containers and non-boolean switches', :aggregate_failures do
      expect(rejection('de')).to eq('options must be an object')
      expect(rejection({ 'channel' => 'de' })).to eq('options.channel must be an object')
      expect(rejection({ 'filters' => { 'exclude' => {} } })).to eq('options.filters.exclude must be an array')
      expect(rejection({ 'filters' => { 'exclude' => ['x'] } })).to eq('options.filters.exclude[] must be an object')
      expect(rejection({ 'auto_source' => { 'cleanup' => { 'keep_sponsored' => 'yes' } } }))
        .to eq('options.auto_source.cleanup.keep_sponsored must be a boolean')
    end

    it 'rejects options over the byte cap, but not at it', :aggregate_failures do
      at_cap = { channel: { time_zone: 'UTC' } }
      stub_const("#{described_class}::MAX_BYTES", JSON.generate(at_cap).bytesize)

      expect(described_class.parse(at_cap)).to eq(at_cap)
      expect(rejection({ channel: { time_zone: 'UTC0' } })).to eq("options exceed #{described_class::MAX_BYTES} bytes")
    end

    it 'rejects schema-invalid values through the gem validator', :aggregate_failures do
      expect(rejection({ 'channel' => { 'language' => 'German' } })).to include('language')
      expect(rejection({ 'filters' => { 'exclude' => [{ 'field' => 'body', 'contains' => 'x' }] } }))
        .to include('field')
    end

    it 'rejects unknown time zones and accepts a null one', :aggregate_failures do
      expect(rejection({ 'channel' => { 'time_zone' => 'Mars/Olympus' } })).to eq('Invalid time_zone')
      expect(described_class.parse({ 'channel' => { 'time_zone' => nil } })).to eq(channel: { time_zone: nil })
    end
  end
end
