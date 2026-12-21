# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::Contracts::Request do
  let(:request) { Rack::Request.new(Rack::MockRequest.env_for('/legacy.json?page=2')) }

  def request_tuple(parsed)
    [parsed.target_kind, parsed.feed_name, parsed.token, parsed.params]
  end

  it 'builds a static request with normalized feed name', :aggregate_failures do
    parsed = described_class.from_rack_request(request, target_kind: :static, identifier: 'legacy.json')

    expect(request_tuple(parsed)).to eq(
      [:static, 'legacy', nil, { 'page' => '2' }]
    )
  end

  it 'builds a token request with normalized token', :aggregate_failures do
    parsed = described_class.from_rack_request(request, target_kind: :token, identifier: 'token.json')

    expect(request_tuple(parsed)).to eq(
      [:token, nil, 'token', { 'page' => '2' }]
    )
  end

  it 'takes params from the query, never the body' do
    env = Rack::MockRequest.env_for('/legacy.json?page=2', method: 'POST', params: { 'page' => '3' })
    parsed = described_class.from_rack_request(Rack::Request.new(env), target_kind: :static, identifier: 'legacy')

    expect(parsed.params).to eq('page' => '2')
  end
end
