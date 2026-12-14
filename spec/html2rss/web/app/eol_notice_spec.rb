# frozen_string_literal: true

require 'spec_helper'
require 'rss'
require_relative '../../../../app/eol_notice'

RSpec.describe Html2rss::Web::EolNotice do
  let(:feed) do
    RSS::Maker.make('2.0') do |maker|
      maker.channel.title = 'title'
      maker.channel.link = 'https://example.com'
      maker.channel.description = 'description'
      maker.items.new_item do |item|
        item.title = 'existing'
        item.link = 'https://example.com/1'
      end
    end
  end

  let(:now) { Time.utc(2026, 12, 14, 10, 30) }

  describe '.add_to' do
    subject(:notice) { described_class.add_to(feed, now:).channel.items.first }

    it 'prepends one item to the existing items' do
      expect(described_class.add_to(feed, now:).channel.items.map(&:title))
        .to eq [described_class::TITLE, 'existing']
    end

    it 'uses a per-month, non-permalink guid', :aggregate_failures do
      expect(notice.guid.content).to eq 'html2rss-web-eol-2026-12'
      expect(notice.guid.isPermaLink).to be false
    end

    it 'dates the item on the first of the month in UTC' do
      expect(notice.pubDate).to eq Time.utc(2026, 12, 1)
    end

    it 'links to the migration guide and names the successor image', :aggregate_failures do
      expect(notice.link).to eq described_class::GUIDE_URL
      expect(notice.description).to include('html2rss/web', described_class::GUIDE_URL)
    end

    it 'adds the item only once per month' do
      2.times { described_class.add_to(feed, now:) }

      expect(feed.channel.items.count { |item| item.guid&.content == 'html2rss-web-eol-2026-12' }).to eq 1
    end

    it 'uses the UTC month when the local time is still in the previous month' do
      local = Time.new(2026, 11, 30, 23, 30, 0, '-05:00')

      expect(described_class.add_to(feed, now: local).channel.items.first.guid.content)
        .to eq 'html2rss-web-eol-2026-12'
    end
  end

  describe '.warn_at_boot' do
    it 'prints one warning naming the successor image and the guide' do
      expect { described_class.warn_at_boot }
        .to output(%r{html2rss/web.*#{Regexp.escape(described_class::GUIDE_URL)}}o).to_stderr
    end
  end
end
