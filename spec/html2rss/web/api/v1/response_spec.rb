# frozen_string_literal: true

require 'spec_helper'
require 'rack/response'

RSpec.describe Html2rss::Web::Api::V1::Response do
  describe '.success' do
    it 'wraps data in the success envelope without meta', :aggregate_failures do
      payload = described_class.success(data: { a: 1 })

      expect(payload).to eq(success: true, data: { a: 1 })
      expect(payload).not_to have_key(:meta)
    end

    it 'includes meta only when given' do
      expect(described_class.success(data: {}, meta: { total: 0 })).to eq(success: true, data: {}, meta: { total: 0 })
    end

    it 'keeps empty-hash meta as given' do
      expect(described_class.success(data: 1, meta: {})).to include(meta: {})
    end

    it 'does not touch a response when none is given', :aggregate_failures do
      expect { described_class.success(data: 1, status: 201) }.not_to raise_error
    end

    it 'sets JSON content type and the default 200 status on the given response', :aggregate_failures do
      response = Rack::Response.new
      described_class.success(data: 1, response:)

      expect(response['Content-Type']).to eq('application/json')
      expect(response.status).to eq(200)
    end

    it 'sets the requested status on the given response', :aggregate_failures do
      response = Rack::Response.new
      payload = described_class.success(data: { feed: 1 }, meta: { created: true }, response:, status: 201)

      expect(response.status).to eq(201)
      expect(payload).to eq(success: true, data: { feed: 1 }, meta: { created: true })
    end

    it 'overrides a previous status on the response' do
      response = Rack::Response.new([], 404)
      described_class.success(data: 1, response:)

      expect(response.status).to eq(200)
    end
  end
end
