# frozen_string_literal: true

require 'json'

module Html2rss
  module Web
    ##
    # Gate for the client-authored Customize options signed into a feed token beside its selectors.
    #
    # Only an allow-listed, config-shaped subset is accepted: item filters, the auto-source sponsored
    # cleanup switch, and the channel language and time zone. Like {SelectorsDocument}, {.parse} runs on
    # create and again after the token signature verified.
    module CustomizeOptionsDocument
      # Keeps the signed token inside the {FeedToken::Codec::MAX_INFLATED_BYTES} budget.
      MAX_BYTES = 1_024
      # Accepted key tree; a one-element array describes every array entry, nil marks a leaf the gem validates.
      ALLOWED = {
        filters: { exclude: [{ field: nil, contains: nil }] },
        auto_source: { cleanup: { keep_sponsored: nil } },
        channel: { language: nil, time_zone: nil }
      }.freeze
      # Top-level request body keys that carry options, beside url and selectors.
      KEYS = ALLOWED.keys.map(&:name).freeze
      # Placeholder channel so schema validation can judge the options alone.
      VALIDATION_CHANNEL_URL = 'https://example.com/'
      private_constant :ALLOWED, :VALIDATION_CHANNEL_URL

      class << self
        ##
        # @param raw [Object] client or decoded-token options; nil or empty means none
        # @param selectors [Hash{Symbol=>Object}, nil] validated selectors the options ride with
        # @return [Hash{Symbol=>Object}, nil] validated options, nil when absent
        # @raise [Html2rss::Web::BadRequestError] when not allow-listed, too large, combined with selectors on the
        #   auto-source path, or schema-invalid
        def parse(raw, selectors: nil)
          return if raw.nil? || raw == {}

          enforce_shape!(raw, ALLOWED, 'options')
          options = HashUtil.deep_symbolize_keys(raw)
          enforce_size!(options)
          if selectors && options.key?(:auto_source)
            raise BadRequestError,
                  'auto_source options require automatic extraction'
          end

          validate!(options)
          options
        end

        private

        # @param value [Object]
        # @param shape [Hash, Array, nil]
        # @param path [String]
        # @return [void]
        # @raise [Html2rss::Web::BadRequestError] on a non-object, non-array, or unknown key
        def enforce_shape!(value, shape, path)
          case shape
          in Hash then enforce_object!(value, shape, path)
          in [entry] then enforce_array!(value, entry, path)
          in nil then nil
          end
        end

        # @param value [Object]
        # @param entry [Hash, nil] shape of every array entry
        # @param path [String]
        # @return [void]
        def enforce_array!(value, entry, path)
          raise BadRequestError, "#{path} must be an array" unless value.instance_of?(Array)

          value.each { |item| enforce_shape!(item, entry, "#{path}[]") }
        end

        # @param value [Object]
        # @param shape [Hash{Symbol=>Object}]
        # @param path [String]
        # @return [void]
        def enforce_object!(value, shape, path)
          raise BadRequestError, "#{path} must be an object" unless value.instance_of?(Hash)

          value.each do |key, child|
            name = key.to_sym
            raise BadRequestError, "Unknown customize option: #{path}.#{key}" unless shape.key?(name)

            enforce_shape!(child, shape.fetch(name), "#{path}.#{key}")
          end
        end

        # @param options [Hash{Symbol=>Object}]
        # @return [void]
        def enforce_size!(options)
          return if JSON.generate(options).bytesize <= MAX_BYTES

          raise BadRequestError, "options exceed #{MAX_BYTES} bytes"
        end

        # @param options [Hash{Symbol=>Object}]
        # @return [void]
        # @raise [Html2rss::Web::SchemaInvalidError] when the gem schema rejects the options
        def validate!(options)
          report = Config.validate({ auto_source: {}, **options,
                                     channel: { **options[:channel], url: VALIDATION_CHANNEL_URL } })
          raise SchemaInvalidError, report unless report.success?
        end
      end
    end
  end
end
