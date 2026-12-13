# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Local feed served by alias', type: :request do
  include Rack::Test::Methods

  include_context 'with a local feeds directory'

  def app = Html2rss::Web::App.freeze.app

  let(:page) { stub_request(:get, 'https://example.com/news').to_return(headers: { 'Content-Type' => 'text/html' }, body: '<ul><li><a href="/a">A</a></li></ul>') }

  before do
    Html2rss::Web::Feeds::Cache.clear!(reason: 'spec')
    place_feed('news.yml', feed_yaml(registry: { aliases: ['old-key'] }, directory: { title: 'Example News' }))
    page
  end

  it 'serves /<alias>.rss and shares the cache entry with /<id>.rss', :aggregate_failures do
    get '/old-key.rss'
    expect(last_response.status).to eq(200)

    get '/example.com/news.rss'
    expect(last_response.status).to eq(200)
    expect(page).to have_been_requested.once
  end
end
