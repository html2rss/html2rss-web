# frozen_string_literal: true

require 'base64'
require 'json'
require 'zlib'
require 'openssl'

module Html2rss
  module Web
    ##
    # Immutable feed-token value object.
    #
    # Wire encoding and signature verification are unified inside this class to
    # keep the token lifetime concerns cohesive.
    FeedToken = Data.define(:username, :url, :expires_at, :signature, :strategy) do
      # @return [Boolean]
      def expired?
        Time.now.to_i > expires_at
      end

      # @param candidate_url [String]
      # @return [Boolean]
      def valid_for_url?(candidate_url)
        url == candidate_url
      end
    end

    class FeedToken
      DEFAULT_EXPIRY = 315_360_000

      class << self
        # @param username [String]
        # @param url [String]
        # @param strategy [String, nil]
        # @param expires_in [Integer] seconds (default: 10 years)
        # @return [String, nil] encoded signed token when inputs are valid.
        def generate(username, url, strategy: nil, expires_in: DEFAULT_EXPIRY)
          token = Signer.create(username:, url:, strategy:, expires_in:, secret_key: RuntimeEnv.secret_key)
          token && Codec.encode(token)
        end

        # Decodes and verifies an encoded token, recording usage and the request strategy.
        #
        # @param encoded [String, nil]
        # @return [Html2rss::Web::FeedToken, nil]
        def validate(encoded)
          decoded = Codec.decode(encoded) or return

          validated = Signer.validate_decoded(decoded, decoded.url, RuntimeEnv.secret_key)
          if (strategy = validated&.strategy) && (context = RequestContext.current)
            RequestContext.set!(context.with(strategy:))
          end
          SecurityLogger.log_token_usage(encoded, decoded.url, !validated.nil?)
          validated
        end
      end

      ##
      # zlib + URL-safe Base64 codec for feed-token wire payloads.
      module Codec
        # Largest inflated wire document accepted. Sized from the largest legitimate token: a URL of
        # UrlValidator::MAX_URL_LENGTH characters (JSON escapes a control character as \u00XX, 6 bytes, the
        # widest case), a 100-character username, a 50-character strategy, a 64-character signature and
        # the JSON framing total about 13 KB.
        MAX_INFLATED_BYTES = 16_384

        # Largest encoded token accepted: base64 of MAX_INFLATED_BYTES plus deflate framing slack.
        MAX_ENCODED_BYTES = ((MAX_INFLATED_BYTES + 2) / 3 * 4) + 64

        class << self
          # @param token [Html2rss::Web::FeedToken]
          # @return [String]
          def encode(token)
            compressed = Zlib::Deflate.deflate(wire_document(token).to_json)
            Base64.urlsafe_encode64(compressed)
          end

          # @param encoded_token [String, nil]
          # @return [Html2rss::Web::FeedToken, nil]
          def decode(encoded_token)
            return unless encoded_token && encoded_token.bytesize <= MAX_ENCODED_BYTES

            token_data = parse_token_data(encoded_token)
            return unless valid_token_data?(token_data)

            decoded_token(token_data)
          rescue JSON::ParserError, ArgumentError, Zlib::DataError, Zlib::BufError
            nil
          end

          private

          # @param token [Html2rss::Web::FeedToken]
          # @return [Hash{Symbol=>Object}]
          def wire_document(token)
            payload = { u: token.username, l: token.url, e: token.expires_at }
            payload[:t] = token.strategy if token.strategy
            { p: payload, s: token.signature }
          end

          # @param encoded_token [String]
          # @return [Hash{Symbol=>Object}]
          def parse_token_data(encoded_token)
            inflated = inflate_bounded(Base64.urlsafe_decode64(encoded_token))
            JSON.parse(inflated, symbolize_names: true) if inflated
          end

          # Streams the inflate and aborts once the output passes MAX_INFLATED_BYTES.
          #
          # @param compressed [String]
          # @return [String, nil] inflated bytes, or nil when the stream is unfinished.
          # @raise [Zlib::DataError] when the inflated output exceeds MAX_INFLATED_BYTES.
          def inflate_bounded(compressed)
            inflater = Zlib::Inflate.new
            output = +''
            begin
              inflater.inflate(compressed) { |chunk| append_bounded(output, chunk) }
              output if inflater.finished?
            ensure
              inflater.close
            end
          end

          # @param output [String]
          # @param chunk [String]
          # @return [void]
          def append_bounded(output, chunk)
            output << chunk
            raise Zlib::DataError if output.bytesize > MAX_INFLATED_BYTES
          end

          # @param token_data [Hash{Symbol=>Object}]
          # @return [Html2rss::Web::FeedToken]
          def decoded_token(token_data)
            payload, signature = token_data.values_at(:p, :s)
            username, url, expires_at, strategy = payload.values_at(:u, :l, :e, :t)
            FeedToken.new(username:, url:, expires_at:, signature:, strategy:)
          end

          # @param token_data [Object]
          # @return [Boolean]
          def valid_token_data?(token_data)
            case token_data
            in { s: String => signature, p: { u: String, l: String, e: Integer } => payload }
              !signature.empty? && (payload[:t] in nil | String)
            else
              false
            end
          end
        end
      end

      ##
      # HMAC-SHA256 creation and verification for feed tokens.
      module Signer
        HMAC_ALGORITHM = 'SHA256'

        class << self
          # @param username [String]
          # @param url [String]
          # @param secret_key [String]
          # @param strategy [String, nil]
          # @param expires_in [Integer]
          # @return [Html2rss::Web::FeedToken, nil]
          def create(username:, url:, secret_key:, strategy: nil, expires_in: DEFAULT_EXPIRY)
            return unless valid_inputs?(username, url, secret_key, strategy)

            expires_at = Time.now.to_i + expires_in
            signature = sign(secret_key, signature_payload(username, url, expires_at, strategy))
            FeedToken.new(username:, url:, expires_at:, signature:, strategy:)
          end

          # Validates signature, URL binding, and expiry for an already-decoded token.
          #
          # @param token [Html2rss::Web::FeedToken, nil]
          # @param expected_url [String, nil]
          # @param secret_key [String]
          # @return [Html2rss::Web::FeedToken, nil]
          def validate_decoded(token, expected_url, secret_key)
            return unless token
            return unless valid_signature?(token, secret_key)
            return unless token.valid_for_url?(expected_url)
            return if token.expired?

            token
          end

          # @param token [Html2rss::Web::FeedToken]
          # @param secret_key [String]
          # @return [Boolean]
          def valid_signature?(token, secret_key)
            return false unless valid_secret_key?(secret_key)

            expected_signature = sign(secret_key, signature_payload(
                                                    token.username, token.url, token.expires_at, token.strategy
                                                  ))
            signatures_match?(token.signature, expected_signature)
          end

          private

          # @param username [String]
          # @param url [String]
          # @param expires_at [Integer]
          # @param strategy [String, nil]
          # @return [Hash{Symbol=>Object}]
          def signature_payload(username, url, expires_at, strategy)
            payload = { username:, url:, expires_at: }
            payload[:strategy] = strategy if strategy
            payload
          end

          # @param secret_key [String]
          # @param payload [Hash]
          # @return [String]
          def sign(secret_key, payload)
            OpenSSL::HMAC.hexdigest(HMAC_ALGORITHM, secret_key, JSON.generate(payload))
          end

          # @param first [String, nil]
          # @param second [String]
          # @return [Boolean]
          def signatures_match?(first, second)
            return false unless first

            OpenSSL.secure_compare(first, second)
          end

          # @param username [Object]
          # @param url [Object]
          # @param secret_key [Object]
          # @param strategy [Object]
          # @return [Boolean]
          def valid_inputs?(username, url, secret_key, strategy)
            valid_username?(username) && UrlValidator.valid_url?(url) && valid_secret_key?(secret_key) &&
              valid_strategy?(strategy)
          end

          # @param username [Object]
          # @return [Boolean]
          def valid_username?(username)
            username.is_a?(String) && username.length <= 100 && username.match?(/\A[a-zA-Z0-9_-]+\z/)
          end

          # @param secret_key [Object]
          # @return [Boolean]
          def valid_secret_key?(secret_key)
            secret_key.is_a?(String) && !secret_key.empty?
          end

          # @param strategy [Object]
          # @return [Boolean]
          def valid_strategy?(strategy)
            return true if strategy.nil?

            strategy.is_a?(String) && strategy.length <= 50 && strategy.match?(/\A[a-z0-9_]+\z/)
          end
        end
      end
    end
  end
end
