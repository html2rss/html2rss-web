# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::ConditionalGet do
  let(:body) { '<rss/>' }
  let(:etag) { %("#{Digest::SHA256.hexdigest(body)}") }
  let(:response) { Rack::Response.new }

  def call_with(if_none_match)
    env = Rack::MockRequest.env_for('/feed.xml')
    env['HTTP_IF_NONE_MATCH'] = if_none_match if if_none_match
    described_class.call(body, response:, request: Rack::Request.new(env))
  end

  describe '.call' do
    it 'returns the body with a strong ETag of its bytes when no If-None-Match is sent', :aggregate_failures do
      response.status = 200

      expect(call_with(nil)).to eq(body)
      expect(response['ETag']).to eq(etag)
      expect(response.status).to eq(200)
    end

    it 'turns a matching If-None-Match into a bodiless 304 that keeps the ETag', :aggregate_failures do
      ["\"a\", #{etag}", "\"a\",#{etag}", " #{etag} ", "W/#{etag}", '*', etag].each do |if_none_match|
        response.status = 200

        expect(call_with(if_none_match)).to eq(''), if_none_match
        expect(response.status).to eq(304), if_none_match
        expect(response['ETag']).to eq(etag)
      end
    end

    it 'leaves non-200 responses without an ETag, even for If-None-Match *', :aggregate_failures do
      [201, 304, 422, 502].each do |status|
        response.status = status

        expect(call_with('*')).to eq(body)
        expect(response.status).to eq(status)
        expect(response['ETag']).to be_nil
      end
    end

    it 'keeps the body and status for a non-matching If-None-Match', :aggregate_failures do
      ['"a"', 'W/"a"', etag.delete('"'), "#{etag}x", ''].each do |if_none_match|
        response.status = 200

        expect(call_with(if_none_match)).to eq(body), if_none_match
        expect(response.status).to eq(200), if_none_match
      end
    end
  end
end
