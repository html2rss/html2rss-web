# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::Customize::Preview do
  let(:account) { { username: 'alice', allowed_urls: ['*'] } }
  let(:url) { 'https://example.com/a' }
  let(:selectors) { { items: { selector: 'article' } } }
  let(:result) do
    instance_double(
      Html2rss::Curation::Test::Result,
      item_count: 2,
      items: [{ title: 'A', url: 'https://example.com/a', published_at: nil, description: 'd', image: nil,
                categories: [] }],
      quality_report: rated('ok'),
      failure_kind: :empty_extraction,
      validation_issues: [double(to_h: { code: 'x' })],
      error: nil,
      dom_outline: []
    )
  end

  def rated(rating)
    instance_double(Html2rss::Curation::Test::QualityReport, to_h: { score: 1 }, rating:)
  end

  before do
    allow(Html2rss::Web::Api::V1::Customize::Access).to receive(:ensure_live_fetch_allowed!).and_return(account)
    allow(Html2rss).to receive(:test).and_return(result)
  end

  it 'runs live access checks for the account' do
    described_class.call(customize_request({ url: }))

    expect(Html2rss::Web::Api::V1::Customize::Access).to have_received(:ensure_live_fetch_allowed!)
      .with(instance_of(Rack::Request))
  end

  it 'fetches the page inside the customize page cache scope' do
    allow(Html2rss::Web::Api::V1::Customize::PageCache).to receive(:within).and_call_original
    described_class.call(customize_request({ url: }))

    expect(Html2rss::Web::Api::V1::Customize::PageCache).to have_received(:within)
  end

  it 'sets the JSON content type' do
    request = customize_request({ url: })
    described_class.call(request)

    expect(request.response['Content-Type']).to eq('application/json')
  end

  it 'symbolizes a string failure kind' do
    allow(result).to receive(:failure_kind).and_return('blocked')

    expect(described_class.call(customize_request({ url: }))[:data][:failure_kind]).to eq(:blocked)
  end

  it 'fetches with the strategy the person pinned', :aggregate_failures do
    described_class.call(customize_request({ url:, selectors:, strategy: 'botasaurus' }))

    expect(Html2rss).to have_received(:test) do |config, **|
      expect(config[:strategy]).to eq(:botasaurus)
    end
  end

  it 'rejects a registered strategy GET /strategies does not publish' do
    expect { described_class.call(customize_request({ url:, selectors:, strategy: 'faraday' })) }
      .to raise_error(Html2rss::Web::BadRequestError, 'Unsupported strategy')
  end

  it 'rejects an unknown strategy' do
    expect { described_class.call(customize_request({ url:, selectors:, strategy: 'nope' })) }
      .to raise_error(Html2rss::Web::BadRequestError)
  end

  it 'asks core for up to SAMPLE_LIMIT items' do
    described_class.call(customize_request({ url:, selectors: }))

    expect(Html2rss).to have_received(:test).with(anything, min_items: 1, sample_limit: described_class::SAMPLE_LIMIT,
                                                            request_id: nil)
  end

  it 'selects result fields without the RSS document', :aggregate_failures do
    data = described_class.call(customize_request({ url:, selectors: }))[:data]

    expect(data).to eq(
      item_count: 2, sample_items: [{ title: 'A', url: 'https://example.com/a', published_at: nil }],
      quality_report: { score: 1 },
      failure_kind: :empty_extraction, validation_issues: [{ code: 'x' }], failure: nil, dom_outline: []
    )
  end

  it 'tolerates a result without report, kind or issues' do
    bare = instance_double(Html2rss::Curation::Test::Result, item_count: 0, items: [], quality_report: nil, error: nil,
                                                             failure_kind: nil, validation_issues: nil, dom_outline: [])
    allow(Html2rss).to receive(:test).and_return(bare)

    expect(described_class.call(customize_request({ url: }))[:data])
      .to eq(item_count: 0, sample_items: [], quality_report: nil, failure_kind: nil, validation_issues: nil,
             failure: nil, dom_outline: [])
  end

  it 'expands config through GeneratorInput with the signed-selectors shape', :aggregate_failures do
    described_class.call(customize_request({ url:, selectors: }))

    expect(Html2rss).to have_received(:test).with(hash_including(channel: { url: }, selectors:),
                                                  min_items: 1, sample_limit: 100, request_id: nil)
  end

  it 'labels the Botasaurus caller as create', :aggregate_failures do
    described_class.call(customize_request({ url: }))

    expect(Html2rss).to have_received(:test)
      .with(hash_including(request: { botasaurus: { caller: 'create' } }),
            min_items: 1, sample_limit: 100, request_id: nil)
  end

  it 'keeps auto_source when no selectors are sent' do
    described_class.call(customize_request({ url: }))

    expect(Html2rss).to have_received(:test).with(hash_including(auto_source: {}), min_items: 1, sample_limit: 100,
                                                                                   request_id: nil)
  end

  it 'rejects schema-invalid selectors before fetching', :aggregate_failures do
    expect { described_class.call(customize_request({ url:, selectors: { items: { selector: '' } } })) }
      .to raise_error(Html2rss::Web::SchemaInvalidError)
    expect(Html2rss).not_to have_received(:test)
  end

  it 'expands top-level options like feed creation does' do
    exclude = [{ field: 'title', contains: 'Ad' }]
    described_class.call(customize_request({ url:, selectors:, filters: { exclude: }, channel: { language: 'de' } }))

    expect(Html2rss).to have_received(:test)
      .with(hash_including(selectors:, filters: { exclude: }, channel: { language: 'de', url: }),
            min_items: 1, sample_limit: 100, request_id: nil)
  end

  it 'rejects auto_source options beside selectors before fetching', :aggregate_failures do
    expect { described_class.call(customize_request({ url:, selectors:, auto_source: { cleanup: {} } })) }
      .to raise_error(Html2rss::Web::BadRequestError, 'auto_source options require automatic extraction')
    expect(Html2rss).not_to have_received(:test)
  end

  it 'raises the fetch error core reported on the result' do
    timed_out = Html2rss::RequestService::RequestTimedOut.new('slow')
    allow(result).to receive(:error).and_return(timed_out)

    expect { described_class.call(customize_request({ url: })) }.to raise_error(timed_out)
  end

  it 'explains an empty extraction in the classifier words, with the page outline', :aggregate_failures do
    outline = [{ selector: 'div.card', count: 12, sample: 'Story' }]
    allow(result).to receive_messages(error: Html2rss::NoItemsError.new('none'), dom_outline: outline)
    data = described_class.call(customize_request({ url: }))[:data]

    expect(data[:failure]).to eq(kind: 'empty', code: 'EXTRACTION_EMPTY',
                                 message: Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message)
    expect(data[:dom_outline]).to eq(outline)
  end

  it 'requires a URL' do
    expect { described_class.call(customize_request({ selectors: })) }
      .to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
  end

  describe '.extract' do
    it 'makes one run that keeps an empty extraction, skips the probe and caches the page', :aggregate_failures do
      allow(Html2rss::Web::Api::V1::Customize::PageCache).to receive(:within).and_call_original

      expect(described_class.extract({ channel: { url: } })).to be(result)
      expect(Html2rss::Web::Api::V1::Customize::PageCache).to have_received(:within)
      expect(Html2rss).to have_received(:test)
        .with({ channel: { url: } }, min_items: 0, probe_native_feed: false, sample_limit: 0,
                                     request_id: nil).once
    end
  end

  describe '.created' do
    let(:feed_result) do
      instance_double(Html2rss::FeedResult,
                      to_json_feed: { items: Array.new(101) { |i| { title: "T#{i}", content_text: 'c' * 300 } } })
    end

    it 'lists the feed items, capped, with the item count of the whole feed', :aggregate_failures do
      preview = described_class.created(feed_result, nil, detailed: true)

      expect(preview.keys).to contain_exactly(:item_count, :sample_items)
      expect(preview[:item_count]).to eq(101)
      expect(preview[:sample_items].size).to eq(described_class::SAMPLE_LIMIT)
      expect(preview[:sample_items].first).to eq(title: 'T0', url: nil, published_at: nil, excerpt: 'c' * 240)
    end

    it 'adds the run\'s Customize fields beneath the feed items when detailed', :aggregate_failures do
      preview = described_class.created(feed_result, result, detailed: true)

      expect(preview).to include(quality_report: { score: 1 }, dom_outline: [], item_count: 101, looks_poor: false)
      expect(preview[:sample_items].first[:title]).to eq('T0')
    end

    it 'adds only the poor rating to the feed items otherwise' do
      expect(described_class.created(feed_result, result, detailed: false).keys)
        .to contain_exactly(:item_count, :sample_items, :looks_poor)
    end

    context 'when core rates the feed poor' do
      before { allow(result).to receive(:quality_report).and_return(rated('poor')) }

      it 'rates the feed poor' do
        expect(described_class.created(feed_result, result, detailed: false)[:looks_poor]).to be(true)
      end
    end

    context 'when core does not rate the feed' do
      before { allow(result).to receive(:quality_report).and_return(rated(nil)) }

      it 'leaves looks_poor out' do
        expect(described_class.created(feed_result, result, detailed: false)).not_to have_key(:looks_poor)
      end
    end
  end
end
