# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::ChannelTitle do
  describe '.for' do
    it 'derives a title from the host and path', :aggregate_failures do
      expect(described_class.for('https://example.com/news/feed')).to eq('example.com: News Feed')
      expect(described_class.for('https://www.bbc.co.uk')).to eq('www.bbc.co.uk')
    end

    it 'returns nil for unparseable or missing urls', :aggregate_failures do
      expect(described_class.for('not a url')).to be_nil
      expect(described_class.for(nil)).to be_nil
      expect(described_class.for('')).to be_nil
    end
  end
end
