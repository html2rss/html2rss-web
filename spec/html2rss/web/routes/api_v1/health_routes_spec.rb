# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Routes::ApiV1::HealthRoutes, type: :request do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:health) { Html2rss::Web::Api::V1::Health }
  let(:handlers) { %i[show ready live] }

  before do
    allow(health).to receive_messages(show: { kind: 'show' }, ready: { kind: 'ready' }, live: { kind: 'live' })
  end

  {
    '/api/v1/health' => :show,
    '/api/v1/health/ready' => :ready,
    '/api/v1/health/live' => :live
  }.each do |path, handler|
    it "serves GET #{path} through Health.#{handler} as JSON", :aggregate_failures do
      get path

      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Type']).to eq('application/json')
      expect(JSON.parse(last_response.body)).to eq('kind' => handler.to_s)
      expect(health).to have_received(handler).with(kind_of(Roda::RodaRequest)).once
      (handlers - [handler]).each { |other| expect(health).not_to have_received(other) }
    end

    it "does not serve POST #{path}", :aggregate_failures do
      post path

      expect(last_response.status).not_to eq(200)
      expect(health).not_to have_received(handler)
    end
  end

  it 'marks health requests as API targets' do
    allow(health).to receive(:show) { |router| { target: router.env[Html2rss::Web::RequestTarget::ENV_KEY].to_s } }

    get '/api/v1/health'

    expect(JSON.parse(last_response.body)).to eq('target' => 'api')
  end

  it 'does not route unknown health sub-paths to a handler', :aggregate_failures do
    get '/api/v1/healthy'

    expect(last_response.status).to eq(404)
    expect(health).not_to have_received(:show)
  end
end
