# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::RequestTarget do
  describe 'RATE_LIMIT_EXEMPT' do
    # `/` only serves the static index file, so each request is cheap, and clients behind one shared address
    # would otherwise spend their feed budget on page loads. The exemption is deliberate.
    it 'exempts the root, assets and health probes by choice' do
      %w[/ /assets/app.js /api/v1/health /api/v1/health/ready].each do |path|
        expect(described_class::RATE_LIMIT_EXEMPT.match?(path)).to be(true), path
      end
    end

    it 'does not exempt lookalikes' do
      %w[/api/v1/healthz-evil /api/v1/feeds/x /assets /foo /api/v1].each do |path|
        expect(described_class::RATE_LIMIT_EXEMPT.match?(path)).to be(false), path
      end
    end
  end

  describe '.api_path?' do
    it 'matches the API root prefix only' do
      expect(described_class.api_path?('/api/v1/configs')).to be(true)
      expect(described_class.api_path?('/news')).to be(false)
    end
  end
end
