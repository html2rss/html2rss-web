# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Routes::FeedPages do
  describe '.feed_path?' do
    it 'accepts extensionless names and json, xml and rss feed names', :aggregate_failures do
      %w[/news /news.json /news.xml /news.rss /a.b.json /.json].each do |path|
        expect(described_class.feed_path?(path)).to be(true), path
      end
    end

    it 'rejects the root, empty paths and other file extensions', :aggregate_failures do
      ['/', '', '/news.txt', '/news.json.bak', '/news.', '/.hidden', '/a.b'].each do |path|
        expect(described_class.feed_path?(path)).to be(false), path
      end
    end

    it 'strips only the leading slash and accepts nil-like input', :aggregate_failures do
      expect(described_class.feed_path?('news')).to be(true)
      expect(described_class.feed_path?(nil)).to be(false)
      expect(described_class.feed_path?('//')).to be(true)
      expect(described_class.feed_path?('/a/b.txt')).to be(false)
    end
  end
end
