# frozen_string_literal: true

require 'digest'

module Html2rss
  module Web
    module Feeds
      ##
      # Validator and conditional GET for feed bodies (RFC 9110 8.8.3, 13.1.2, 15.4.5).
      #
      # One cached entry renders the same bytes per representation (core fixes the build date at scrape time),
      # so the body digest is a strong validator. Empty and error responses get none: a 304 replaces only a 200.
      module ConditionalGet
        class << self
          # Tags a 200 body with its ETag; when +If-None-Match+ matches, the response becomes a bodiless 304 that
          # keeps every other header the 200 carries. Other statuses pass through untouched.
          #
          # @param body [String]
          # @param response [Rack::Response]
          # @param request [Rack::Request]
          # @return [String] the body, or an empty body when the client already holds it
          def call(body, response:, request:)
            return body unless response.status == 200

            etag = %("#{Digest::SHA256.hexdigest(body)}")
            response['ETag'] = etag
            return body unless matches?(request.get_header('HTTP_IF_NONE_MATCH'), etag)

            response.status = 304
            ''
          end

          private

          # Weak comparison, as If-None-Match requires.
          #
          # @param header [String, nil]
          # @param etag [String]
          # @return [Boolean]
          def matches?(header, etag)
            header.to_s.split(',').any? do |tag|
              candidate = tag.strip.delete_prefix('W/')
              candidate == '*' || candidate == etag
            end
          end
        end
      end
    end
  end
end
