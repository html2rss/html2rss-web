# frozen_string_literal: true

require 'rack/mock'

##
# Builds JSON POST requests for customize handlers under unit test.
module CustomizeRequestHelper
  # @param body [Hash, String]
  # @param env [Hash] extra Rack env
  # @return [Rack::Request]
  def customize_request(body, **env)
    json = body.is_a?(String) ? body : body.to_json
    env = Rack::MockRequest.env_for('/api/v1/feeds/x', method: 'POST', input: json,
                                                       'CONTENT_TYPE' => 'application/json', **env)
    Rack::Request.new(env).tap { |r| r.define_singleton_method(:response) { @response ||= Rack::Response.new } }
  end
end

RSpec.configure { |config| config.include CustomizeRequestHelper }
