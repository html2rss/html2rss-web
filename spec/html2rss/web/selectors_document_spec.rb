# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::SelectorsDocument do
  let(:selectors) { { items: { selector: 'article', enhance: true } } }

  def selectors_with_gsub(pattern)
    {
      items: { selector: 'article' },
      title: { selector: 'h2', post_process: [{ name: 'gsub', pattern:, replacement: ' ' }] }
    }
  end

  describe '.parse' do
    it 'symbolizes keys and leaves the caller hash untouched', :aggregate_failures do
      raw = { 'items' => { 'selector' => +'article', 'enhance' => false } }

      expect(described_class.parse(raw)).to eq(items: { selector: 'article', enhance: false })
      expect(raw.keys).to eq(['items'])
    end

    it 'treats nil and an empty object as no selectors', :aggregate_failures do
      expect(described_class.parse(nil)).to be_nil
      expect(described_class.parse({})).to be_nil
    end

    it 'rejects a non-object' do
      expect { described_class.parse('article') }
        .to raise_error(Html2rss::Web::BadRequestError, 'selectors must be an object')
    end

    it 'rejects selectors over the byte cap' do
      raw = { items: { selector: 'a' * (described_class::MAX_BYTES + 1) } }

      expect { described_class.parse(raw) }
        .to raise_error(Html2rss::Web::BadRequestError, "selectors exceed #{described_class::MAX_BYTES} bytes")
    end

    it 'accepts selectors of exactly the byte cap' do
      padding = described_class::MAX_BYTES - JSON.generate(items: { selector: '' }).bytesize
      raw = { items: { selector: 'a' * padding } }

      expect(described_class.parse(raw)).to eq(raw)
    end

    it 'raises SchemaInvalidError carrying the gem report as message', :aggregate_failures do
      expect do
        described_class.parse(items: { selector: '' })
      end.to raise_error(Html2rss::Web::SchemaInvalidError) { |error|
               expect(error.report).not_to be_success
               expect(error.message).to eq(error.report.to_s)
             }
    end

    it 'leaves gsub pattern bounds to the gem compile step', :aggregate_failures do
      expect(described_class.parse(selectors_with_gsub('\\s+')).dig(:title, :post_process, 0, :pattern)).to eq('\\s+')
      expect { described_class.parse(selectors_with_gsub('(a+)+$')) }
        .to raise_error(Html2rss::Web::BadRequestError, /pattern contains nested quantifiers/)
      expect { described_class.parse(selectors_with_gsub('a' * 300)) }
        .to raise_error(Html2rss::Web::BadRequestError, /pattern exceeds 256 characters/)
    end

    it 'accepts valid selectors' do
      expect(described_class.parse(selectors)).to eq(selectors)
    end
  end

  describe '.assess' do
    let(:selectors) { { items: { selector: 'article' } } }

    it 'returns the passing report beside the selectors', :aggregate_failures do
      report, parsed = described_class.assess(JSON.parse(selectors.to_json))

      expect(report).to be_success
      expect(parsed).to eq(selectors)
    end

    it 'judges nil and empty selectors as an empty subtree without returning them', :aggregate_failures do
      allow(Html2rss::Config).to receive(:validate).and_call_original

      [nil, {}].each do |raw|
        report, parsed = described_class.assess(raw)
        expect([report.success?, parsed]).to eq([true, nil])
      end
      expect(Html2rss::Config).to have_received(:validate).with(hash_including(selectors: {})).twice
    end

    it 'returns the failing report without selectors', :aggregate_failures do
      report, parsed = described_class.assess(items: { selector: '' })

      expect(report).not_to be_success
      expect(parsed).to be_nil
    end

    it 'keeps non-object and oversized documents a 400', :aggregate_failures do
      expect do
        described_class.assess('x')
      end.to raise_error(Html2rss::Web::BadRequestError, 'selectors must be an object')
      expect { described_class.assess(items: { selector: 'a' * described_class::MAX_BYTES }) }
        .to raise_error(Html2rss::Web::BadRequestError, /selectors exceed/)
    end
  end

  describe '.parse with absent input' do
    it 'returns nil for nil and empty selectors without validating', :aggregate_failures do
      allow(Html2rss::Config).to receive(:validate)

      expect(described_class.parse(nil)).to be_nil
      expect(described_class.parse({})).to be_nil
      expect(Html2rss::Config).not_to have_received(:validate)
    end
  end
end
