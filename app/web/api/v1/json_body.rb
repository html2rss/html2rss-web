# frozen_string_literal: true

require 'json'
require 'protocol/http'
require 'rack/request'
require 'stringio'

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Size-bounded JSON object reader shared by create and customize requests.
        module JsonBody
          MAX_BYTES = 64 * 1024
          # Failures of reading a request body: it ended early (EOFError is an IOError), the connection dropped,
          # or its framing is malformed. They are mapped here, at the body read, and not in ErrorClassifier,
          # because a failed upstream fetch raises some of them too.
          READ_FAILURES = [IOError, Protocol::HTTP::BadRequest, Protocol::HTTP::RemoteError].freeze

          class << self
            ##
            # Parses the request body as a JSON object. An empty body is an empty object.
            # The body is rewound so a later reader can see it.
            #
            # @param request [Rack::Request]
            # @return [Hash{String=>Object}]
            # @raise [Html2rss::Web::BadRequestError] when too large, malformed, or not an object
            def object(request)
              enforce_limit!(request)
              raw = read(request)
              return {} unless raw.match?(/\S/)

              case JSON.parse(raw)
              in Hash => parsed then parsed
              else raise BadRequestError, 'Invalid JSON payload'
              end
            rescue JSON::ParserError
              raise BadRequestError, 'Invalid JSON payload'
            end

            ##
            # Parses a urlencoded or multipart form from at most {MAX_BYTES} of the body, so no framing or
            # encoding lets a form parse more. Temporary files of uploaded parts are removed once parsed.
            #
            # @param request [Rack::Request]
            # @return [Hash{String=>Object}] query and form parameters
            # @raise [Html2rss::Web::BadRequestError] when too large or the body cannot be read
            def form(request)
              enforce_limit!(request)
              request.env[Rack::RACK_INPUT] = StringIO.new(read(request))
              reading { request.params }
            ensure
              request.env[Rack::RACK_TEMPFILES]&.each(&:close!)
            end

            ##
            # Rejects a declared content length over {MAX_BYTES} without reading the body.
            #
            # @param request [Rack::Request]
            # @return [void]
            # @raise [Html2rss::Web::BadRequestError]
            def enforce_limit!(request)
              return unless request.content_length.to_i > MAX_BYTES

              raise BadRequestError, 'Payload too large'
            end

            ##
            # Runs a request-body read and answers its failures with a bad request. Wrap the read only, so a
            # failure in parsing or validation still surfaces.
            #
            # @yield the read of the request body
            # @return [Object] the block's value
            # @raise [Html2rss::Web::BadRequestError] when the body cannot be read
            def reading
              yield
            rescue *READ_FAILURES
              raise BadRequestError, 'Incomplete request body'
            end

            private

            # @param request [Rack::Request]
            # @return [String]
            def read(request)
              raw = reading { request.body&.read(MAX_BYTES + 1).to_s }
              request.body&.rewind
              raise BadRequestError, 'Payload too large' if raw.bytesize > MAX_BYTES

              raw
            end
          end
        end
      end
    end
  end
end
