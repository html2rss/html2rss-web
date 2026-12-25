# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::PageUrl do
  let(:account) { { username: 'alice', allowed_urls: ['*'] } }

  describe '.optional' do
    it 'canonicalizes an allowed URL, trimming whitespace', :aggregate_failures do
      expect(described_class.optional(' https://example.com/a ', account)).to eq('https://example.com/a')
      expect(described_class.optional('https://example.com/a   ', account)).to eq('https://example.com/a')
      expect(described_class.optional("example.com \n", account)).to eq('https://example.com/')
    end

    it 'prefixes https to bare hostnames and protocol-relative URLs', :aggregate_failures do
      expect(described_class.optional(" \n example.com/news", account)).to eq('https://example.com/news')
      expect(described_class.optional('//example.com/news', account)).to eq('https://example.com/news')
      expect(described_class.optional('localhost:3000', account)).to eq('https://localhost:3000/')
    end

    it 'keeps a URL that already carries a scheme', :aggregate_failures do
      expect(described_class.optional('HTTP://Example.com/x', account)).to eq('http://example.com/x')
      expect { described_class.optional('a.bc://example.com', account) }
        .to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
    end

    it 'treats blank input as absent', :aggregate_failures do
      expect(described_class.optional(nil, account)).to be_nil
      expect(described_class.optional('  ', account)).to be_nil
    end

    it 'rejects a malformed URL' do
      expect { described_class.optional('ftp://example.com', account) }
        .to raise_error(Html2rss::Web::BadRequestError, 'Invalid URL format')
    end

    it 'rejects a URL the account may not reach' do
      restricted = { username: 'alice', allowed_urls: ['https://other.example/*'] }

      expect { described_class.optional('https://example.com/a', restricted) }
        .to raise_error(Html2rss::Web::ForbiddenError, 'URL not allowed for this account')
    end
  end

  describe '.required' do
    it 'requires a URL', :aggregate_failures do
      expect(described_class.required('https://example.com/a', account)).to eq('https://example.com/a')
      expect { described_class.required('', account) }
        .to raise_error(Html2rss::Web::BadRequestError, 'URL parameter is required')
    end
  end
end
