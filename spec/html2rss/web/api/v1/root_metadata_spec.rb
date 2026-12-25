# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::RootMetadata do
  let(:router) { instance_double(Roda::RodaRequest, base_url: 'https://feeds.example.test') }

  let(:account) { { username: 'alice' } }

  def metadata(auto_source:, catalog:, customize: auto_source, token: 'secret', authenticated: account)
    allow(Html2rss::Web::Flags).to receive_messages(auto_source_enabled?: auto_source, config_catalog_enabled?: catalog,
                                                    customize_enabled?: customize)
    allow(Html2rss::Web::Auth).to receive_messages(extract_token: token, authenticate: authenticated)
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
        customize: { enabled: true }
      )
    end

    it 'reports instance capabilities when everything is disabled' do
      expect(metadata(auto_source: false, catalog: false)[:instance]).to eq(
        feed_creation: { enabled: false, access_token_required: false },
        catalog: { enabled: false, url: 'https://feeds.example.test/api/v1/configs' },
        customize: { enabled: false }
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

    describe 'demo token' do
      let(:placeholder) { 'CHANGE_ME_ADMIN_TOKEN' }

      def demo_instance(development: true, demo_account: account)
        allow(Html2rss::Web::RuntimeEnv).to receive(:development?).and_return(development)
        allow(Html2rss::Web::AccountManager).to receive(:get_account).with(placeholder).and_return(demo_account)
        metadata(auto_source: true, catalog: true, token: nil)[:instance]
      end

      it 'is published with Customize to every caller of a development instance that accepts it' do
        expect(demo_instance).to include(
          feed_creation: { enabled: true, access_token_required: true, demo_token: placeholder },
          customize: { enabled: true }
        )
      end

      it 'is never published in production, even when an account still uses it' do
        expect(demo_instance(development: false)[:feed_creation]).not_to have_key(:demo_token)
      end

      it 'is not published when the instance has its own token', :aggregate_failures do
        instance = demo_instance(demo_account: nil)
        expect(instance[:feed_creation]).not_to have_key(:demo_token)
        expect(instance).not_to have_key(:customize)
      end
    end

    describe 'customize capability' do
      it 'is reported to the authenticated caller of this request', :aggregate_failures do
        expect(metadata(auto_source: true, catalog: true)[:instance][:customize]).to eq(enabled: true)
        expect(Html2rss::Web::Auth).to have_received(:extract_token).with(router)
        expect(Html2rss::Web::Auth).to have_received(:authenticate).with(router)
      end

      it 'is hidden from a guest without authenticating', :aggregate_failures do
        expect(metadata(auto_source: true, catalog: true, token: nil)[:instance]).not_to have_key(:customize)
        expect(Html2rss::Web::Auth).not_to have_received(:authenticate)
      end

      it 'is hidden when the token does not authenticate' do
        expect(metadata(auto_source: true, catalog: true, authenticated: nil)[:instance]).not_to have_key(:customize)
      end
    end
  end
end
