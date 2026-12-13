# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::RootMetadata do
  let(:router) { instance_double(Roda::RodaRequest, base_url: 'https://feeds.example.test') }

  def metadata(auto_source:, catalog:, refine: auto_source)
    allow(Html2rss::Web::Flags).to receive_messages(auto_source_enabled?: auto_source, config_catalog_enabled?: catalog,
                                                    refine_enabled?: refine)
    described_class.build(router)
  end

  describe '.build' do
    it 'describes the API and links the OpenAPI document on the request base URL', :aggregate_failures do
      expect(metadata(auto_source: true, catalog: true)[:api]).to eq(
        name: 'html2rss-web API',
        description: 'RESTful API for converting websites to RSS feeds',
        openapi_url: 'https://feeds.example.test/openapi.yaml'
      )
    end

    it 'reports instance capabilities when everything is enabled' do
      expect(metadata(auto_source: true, catalog: true)[:instance]).to eq(
        feed_creation: { enabled: true, access_token_required: true },
        catalog: { enabled: true, url: 'https://feeds.example.test/api/v1/configs' },
        refine: { enabled: true }
      )
    end

    it 'reports instance capabilities when everything is disabled' do
      expect(metadata(auto_source: false, catalog: false)[:instance]).to eq(
        feed_creation: { enabled: false, access_token_required: false },
        catalog: { enabled: false, url: 'https://feeds.example.test/api/v1/configs' },
        refine: { enabled: false }
      )
    end

    it 'keeps the feed creation and catalog flags independent', :aggregate_failures do
      mixed = metadata(auto_source: true, catalog: false)[:instance]
      expect(mixed.dig(:feed_creation, :enabled)).to be(true)
      expect(mixed.dig(:catalog, :enabled)).to be(false)

      mixed = metadata(auto_source: false, catalog: true)[:instance]
      expect(mixed.dig(:feed_creation, :enabled)).to be(false)
      expect(mixed.dig(:catalog, :enabled)).to be(true)
    end

    it 'exposes exactly the api and instance keys' do
      expect(metadata(auto_source: true, catalog: true).keys).to eq(%i[api instance])
    end
  end
end
