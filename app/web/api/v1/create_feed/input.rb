# frozen_string_literal: true

require 'json'

module Html2rss
  module Web
    module Api
      module V1
        module CreateFeed
          ##
          # Parses, normalizes and authorizes the client-supplied feed creation input.
          module Input
            MAX_BODY_BYTES = 64 * 1024
            # Top-level body keys collected into the signed Refine options, see {RefineOptionsDocument}.
            REFINE_OPTION_KEYS = %w[filters auto_source channel].freeze
            HOSTNAME_INPUT_REGEXP = %r{
              \A(localhost(?::\d+)?|(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?|(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?)
              (?:[/?#].*)?\z
            }ix

            class << self
              # @param request [Rack::Request] HTTP request (query, form or JSON body).
              # @param account [Hash] authenticated account.
              # @return [FeedMetadata::CreateParams]
              # @raise [BadRequestError, ForbiddenError] on malformed or disallowed input.
              def call(request, account)
                raise BadRequestError, 'Payload too large' if request.content_length.to_i > MAX_BODY_BYTES

                params = request_params(request)
                selectors = validated_selectors(params['selectors'])
                FeedMetadata::CreateParams.new(url: validated_url(params['url'], account),
                                               name: params['name'].to_s.strip.then { it unless it.empty? },
                                               selectors:, options: validated_options(params, selectors))
              end

              private

              def request_params(request)
                return request.params unless request.env['CONTENT_TYPE'].to_s.include?('application/json')

                request.GET.merge(parsed_json_body(request))
              end

              def parsed_json_body(request)
                raw_body = read_limited_body(request)
                return {} unless raw_body.match?(/\S/)

                case JSON.parse(raw_body)
                in Hash => parsed then parsed
                else raise BadRequestError, 'Invalid JSON payload'
                end
              rescue JSON::ParserError
                raise BadRequestError, 'Invalid JSON payload'
              end

              def read_limited_body(request)
                request.body.read(MAX_BODY_BYTES + 1).to_s.tap do |raw_body|
                  request.body.rewind
                  raise BadRequestError, 'Payload too large' if raw_body.bytesize > MAX_BODY_BYTES
                end
              end

              def validated_url(raw_url, account)
                url = normalized_input_url(raw_url)
                raise BadRequestError, 'URL parameter is required' if url.empty?

                url = UrlValidator.canonical_url(url) or raise BadRequestError, 'Invalid URL format'
                raise ForbiddenError, 'URL not allowed for this account' unless UrlValidator.url_allowed?(account, url)

                url
              end

              # Selectors are authored through Refine, so the refine kill switch (mint and render) applies to them.
              def validated_selectors(raw)
                selectors = SelectorsDocument.parse(raw)
                raise ForbiddenError, 'Refine is disabled' if selectors && !Flags.refine_enabled?

                selectors
              end

              # Refine options sit at the top level, config-shaped, under the same mint-and-render kill switch.
              def validated_options(params, selectors)
                options = RefineOptionsDocument.parse(params.slice(*REFINE_OPTION_KEYS), selectors:)
                raise ForbiddenError, 'Refine is disabled' if options && !Flags.refine_enabled?

                options
              end

              def normalized_input_url(raw_url)
                url = raw_url.to_s.strip
                return "https:#{url}" if url.start_with?('//')

                HOSTNAME_INPUT_REGEXP.match?(url) ? "https://#{url}" : url
              end
            end
          end
        end
      end
    end
  end
end
