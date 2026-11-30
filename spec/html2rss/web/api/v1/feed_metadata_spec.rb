# frozen_string_literal: true

require 'spec_helper'
require 'digest'

RSpec.describe Html2rss::Web::Api::V1::FeedMetadata do
  let(:account) { { username: 'alice', token: 'account-token' } }
  let(:name) { 'Example Feed' }
  let(:url) { 'https://example.com/articles' }
  let(:feed_token) { 'generated-token' }

  let(:expected_hash) do
    {
      id: Digest::SHA256.hexdigest('alice:https://example.com/articles:account-token')[0..15],
      name: 'Example Feed',
      url: 'https://example.com/articles',
      username: 'alice',
      feed_token: 'generated-token',
      public_url: '/api/v1/feeds/generated-token',
      json_public_url: '/api/v1/feeds/generated-token.json'
    }
  end

  describe '.build' do
    it 'builds stable feed metadata from creation attributes' do
      expect(described_class.build(account:, name:, url:, feed_token:).to_h).to eq(expected_hash)
    end

    it 'tolerates accounts without a username or token', :aggregate_failures do
      metadata = described_class.build(account: {}, name:, url:, feed_token:)

      expect(metadata.username).to be_nil
      expect(metadata.id).to eq(Digest::SHA256.hexdigest(":#{url}:")[0, 16])
    end
  end
end
