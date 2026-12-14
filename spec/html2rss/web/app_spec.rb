# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'
require 'rss'

require_relative '../../../app'

RSpec.describe Html2rss::Web::App do
  it { expect(described_class).to be < Roda }

  context 'with Rack::Test' do
    include Rack::Test::Methods

    def app = described_class

    it 'responds to /' do
      get '/'
      expect(last_response).to be_ok
    end

    it 'sets CSP headers' do # rubocop:disable RSpec/ExampleLength
      get '/'

      expect(last_response.headers['Content-Security-Policy']).to eq <<~HEADERS.gsub(/\n\s*/, ' ')
        default-src 'none';
        style-src 'self';
        script-src 'self';
        connect-src 'self';
        img-src 'self';
        font-src 'self' data:;
        form-action 'self';
        base-uri 'none';
        frame-ancestors 'self';
        frame-src 'self';
        block-all-mixed-content;
      HEADERS
    end

    it 'shows the end-of-life notice with the migration guide link', :aggregate_failures do
      get '/'

      expect(last_response.body).to include('no longer updated', 'html2rss/web')
      expect(last_response.body).to include(%(href="#{Html2rss::Web::EolNotice::GUIDE_URL}"))
    end

    describe 'config feeds' do
      let(:feed) do
        RSS::Maker.make('2.0') do |maker|
          maker.channel.title = 'title'
          maker.channel.link = 'https://example.com'
          maker.channel.description = 'description'
        end
      end
      let(:guid) { "html2rss-web-eol-#{Time.now.utc.strftime('%Y-%m')}" }

      before do
        allow(Html2rss).to receive(:feed).and_return(feed)
        allow(Html2rss::Configs).to receive(:find_by_name).and_return({ channel: { url: 'https://example.com' } })
        allow(Html2rss::Web::LocalConfig).to receive(:find).and_return({ channel: { url: 'https://example.com' } })
      end

      %w[/example.com/news.rss /example.rss].each do |path|
        it "adds the end-of-life item exactly once to #{path}", :aggregate_failures do
          get path

          expect(last_response).to be_ok
          expect(last_response.headers['Content-Type']).to eq described_class::CONTENT_TYPE_RSS
          expect(last_response.body.scan(%(<guid isPermaLink="false">#{guid}</guid>)).size).to eq 1
        end
      end
    end
  end

  describe '.development?' do
    subject { described_class.development? }

    around do |example|
      ClimateControl.modify(RACK_ENV: env) { example.run }
    end

    context 'when RACK_ENV is development' do
      let(:env) { 'development' }

      it { is_expected.to be true }
    end

    context 'when RACK_ENV is not development' do
      let(:env) { 'test' }

      it { is_expected.to be false }
    end
  end
end
