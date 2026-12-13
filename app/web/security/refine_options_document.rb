# frozen_string_literal: true

require 'json'
require 'tzinfo'

module Html2rss
  module Web
    ##
    # Gate for the client-authored Refine options signed into a feed token beside its selectors.
    #
    # Only an allow-listed, config-shaped subset is accepted: item filters, the auto-source sponsored
    # cleanup switch, and the channel language and time zone. Like {SelectorsDocument}, {.parse} runs on
    # create and again after the token signature verified.
    module RefineOptionsDocument
      # Keeps the signed token inside the {FeedToken::Codec::MAX_INFLATED_BYTES} budget.
      MAX_BYTES = 1_024
      # Accepted key tree; a one-element array describes every array entry, nil marks a leaf the gem validates,
      # :boolean a leaf the gem schema leaves unchecked.
      ALLOWED = {
        filters: { exclude: [{ field: nil, contains: nil }] },
        auto_source: { cleanup: { keep_sponsored: :boolean } },
        channel: { language: nil, time_zone: nil }
      }.freeze
      # Placeholder channel so schema validation can judge the options alone.
      VALIDATION_CHANNEL_URL = 'https://example.com/'
      private_constant :ALLOWED, :VALIDATION_CHANNEL_URL

      class << self
        ##
        # @param raw [Object] client or decoded-token options; nil or empty means none
        # @param selectors [Hash{Symbol=>Object}, nil] validated selectors the options ride with
        # @return [Hash{Symbol=>Object}, nil] validated options, nil when absent
        # @raise [Html2rss::Web::BadRequestError] when not allow-listed, too large, combined with selectors on the
        #   auto-source path, schema-invalid, or naming an unknown time zone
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
        # @param shape [Hash, Array, Symbol, nil]
        # @param path [String]
        # @return [void]
        # @raise [Html2rss::Web::BadRequestError] on a non-object, non-array, non-boolean, or unknown key
        def enforce_shape!(value, shape, path)
          case shape
          in Hash then enforce_object!(value, shape, path)
          in [entry] then enforce_array!(value, entry, path)
          # Shim until core validates the boolean: https://github.com/html2rss/html2rss-web/issues/1312
          in :boolean then raise BadRequestError, "#{path} must be a boolean" unless value in true | false
          in nil then nil
          end
        end

        # @param value [Object]
        # @param entry [Hash, Symbol, nil] shape of every array entry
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
            raise BadRequestError, "Unknown refine option: #{path}.#{key}" unless shape.key?(name)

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
        # @raise [Html2rss::Web::BadRequestError] when the gem schema or the time zone rejects the options
        def validate!(options)
          report = Config.validate({ auto_source: {}, **options,
                                     channel: { **options[:channel], url: VALIDATION_CHANNEL_URL } })
          raise BadRequestError, report unless report.success?

          validate_time_zone!(options.dig(:channel, :time_zone))
        end

        # The gem types time_zone as any string and falls back to UTC at runtime, so name it here.
        # Shim until core validates the zone: https://github.com/html2rss/html2rss-web/issues/1312
        #
        # @param time_zone [String, nil]
        # @return [void]
        def validate_time_zone!(time_zone)
          TZInfo::Timezone.get(time_zone) if time_zone
        rescue TZInfo::InvalidTimezoneIdentifier
          raise BadRequestError, 'Invalid time_zone'
        end
      end
    end
  end
end
