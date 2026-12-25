# frozen_string_literal: true

require 'json'
require 'protocol/http'
require 'rack/request'
require 'stringio'
require 'timeout'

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

          # How far past the limit a rejected body is read and discarded: a client still sending sees the 400
          # only if its body is taken to the end, and a longer one is not worth the connection.
          DISCARD_BYTES = 1024 * 1024
          DISCARD_CHUNK_BYTES = 16 * 1024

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
            # encoding lets a form parse more. The request input is replaced by the bounded copy it parsed from.
            # Temporary files of uploaded parts are removed when parsing ends, whether it returns or raises.
            #
            # @param request [Rack::Request]
            # @return [Hash{String=>Object}] query and form parameters
            # @raise [Html2rss::Web::BadRequestError] when too large or the body cannot be read
            def form(request)
              enforce_limit!(request)
              request.env[Rack::RACK_INPUT] = StringIO.new(read(request))
              request.env[Rack::RACK_MULTIPART_TEMPFILE_FACTORY] = tracking_factory(tempfiles = [])
              reading { request.params }
            ensure
              tempfiles&.each(&:close!)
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
              reject_oversized!(request) if raw.bytesize > MAX_BYTES

              request.body&.rewind
              raw
            end

            # Reads on and discards up to {DISCARD_BYTES} in small chunks, so the connection stays usable when the
            # body ends there; a body that goes on, breaks, or outlasts the request timeout is closed.
            # Then answers too large.
            #
            # @param request [Rack::Request]
            # @raise [Html2rss::Web::BadRequestError] always
            def reject_oversized!(request)
              discard(request.body)
              raise BadRequestError, 'Payload too large'
            end

            # @param body [#read, #close, nil]
            # @return [void]
            def discard(body)
              return unless body

              Timeout.timeout(RuntimeEnv.request_timeout_seconds) { return if drained?(body) }
              body.close
            rescue Timeout::Error, *READ_FAILURES
              body.close
            end

            # @return [Boolean] whether the body ended within {DISCARD_BYTES}
            def drained?(body)
              remaining = DISCARD_BYTES
              while remaining.positive?
                chunk = body.read([DISCARD_CHUNK_BYTES, remaining].min) or return true
                remaining -= chunk.bytesize
              end
              false
            end

            # A tempfile factory that records each file as it is created, so files of a parse that raises are
            # known too.
            #
            # @param files [Array<Tempfile>] receives every created file
            # @return [#call]
            def tracking_factory(files)
              lambda do |filename, content_type|
                Rack::Multipart::Parser::TEMPFILE_FACTORY.call(filename, content_type).tap { files << it }
              end
            end
          end
        end
      end
    end
  end
end
