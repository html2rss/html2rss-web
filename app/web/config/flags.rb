# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Typed feature flag registry and runtime access.
    module Flags
      # @!attribute [r] env_key
      #   @return [String]
      # @!attribute [r] type
      #   @return [Symbol]
      # @!attribute [r] default
      #   @return [Proc] zero-arg callable returning the default
      # @!attribute [r] validator
      #   @return [Proc, nil]
      Definition = Data.define(:env_key, :type, :default, :validator) do
        # @param env_key [String]
        # @param type [Symbol]
        # @param default [Proc] zero-arg callable returning the default
        # @param validator [Proc, nil]
        def initialize(env_key:, type:, default:, validator: nil) = super
      end
      DEFINITIONS = {
        auto_source_enabled: Definition.new(
          env_key: 'AUTO_SOURCE_ENABLED', type: :boolean, default: -> { RuntimeEnv.non_production? }
        ),
        customize_enabled: Definition.new(
          env_key: 'CUSTOMIZE_ENABLED', type: :boolean, default: -> { RuntimeEnv.non_production? }
        ),
        config_catalog_enabled: Definition.new(env_key: 'CONFIG_CATALOG_ENABLED', type: :boolean, default: -> { true }),
        feeds_cache_max_size: Definition.new(
          env_key: 'FEEDS_CACHE_MAX_SIZE', type: :integer, default: -> { 500 }, validator: ->(value) { value >= 1 }
        ),
        rate_limit_enabled: Definition.new(
          env_key: 'RATE_LIMIT_ENABLED', type: :boolean, default: -> { !RuntimeEnv.test? }
        ),
        rate_limit_max_requests: Definition.new(
          env_key: 'RATE_LIMIT_MAX_REQUESTS', type: :integer, default: -> { 60 }, validator: ->(value) { value >= 1 }
        ),
        rate_limit_window_seconds: Definition.new(
          env_key: 'RATE_LIMIT_WINDOW_SECONDS', type: :integer, default: -> { 60 }, validator: ->(value) { value >= 1 }
        ),
        retry_after_timeout_seconds: Definition.new(
          env_key: 'RETRY_AFTER_TIMEOUT_SECONDS', type: :integer, default: -> { 300 }, validator: lambda { |value|
            value >= 1
          }
        )
      }.freeze
      # REFINE_ is the retired prefix of CUSTOMIZE_: a leftover REFINE_ENABLED fails boot as an unknown flag
      # instead of being ignored, which would turn every customized feed into a 403.
      MANAGED_ENV_PREFIXES = %w[
        AUTO_SOURCE_ CONFIG_CATALOG_ CUSTOMIZE_ FEEDS_CACHE_ RATE_LIMIT_ REFINE_ RETRY_AFTER_
      ].freeze
      KNOWN_ENV_KEYS = Set.new(DEFINITIONS.values.map(&:env_key)).freeze

      class << self
        # Validates all known flags and managed env key prefixes.
        #
        # @return [void]
        def validate!
          validate_unknown_feature_keys!
          DEFINITIONS.each_value { |definition| read(definition) }
          nil
        end

        private

        # Defines the public reader for one flag; boolean flags get a +?+ suffix.
        #
        # @param name [Symbol]
        # @param definition [Definition]
        # @return [Symbol]
        def reader(name, definition)
          define_singleton_method(definition.type == :boolean ? :"#{name}?" : name) { read(definition) }
        end

        # @param definition [Definition]
        # @return [Object]
        def read(definition)
          raw = ENV.fetch(definition.env_key, nil)
          value = raw.nil? ? definition.default.call : parse_value(definition, raw)
          validate_value!(definition, value)
          value
        end

        # @param definition [Definition]
        # @param raw [String]
        # @return [Object]
        def parse_value(definition, raw)
          definition.type == :boolean ? raw.strip.downcase == 'true' : parse_integer(definition, raw)
        end

        # @param definition [Definition]
        # @param raw [String]
        # @return [Integer]
        def parse_integer(definition, raw)
          Integer(raw, 10)
        rescue ArgumentError
          raise ArgumentError, "Malformed flag '#{definition.env_key}': expected integer, got '#{raw}'"
        end

        # @param definition [Definition]
        # @param value [Object]
        # @return [void]
        def validate_value!(definition, value)
          return unless definition.validator
          return if definition.validator.call(value)

          raise ArgumentError, "Malformed flag '#{definition.env_key}': value '#{value}' failed constraints"
        end

        # @return [void]
        def validate_unknown_feature_keys!
          unknown = ENV.keys.select do |key|
            MANAGED_ENV_PREFIXES.any? { |prefix| key.start_with?(prefix) } && !KNOWN_ENV_KEYS.include?(key)
          end
          return if unknown.empty?

          raise ArgumentError, "Unknown feature flags: #{unknown.sort.join(', ')}"
        end
      end

      # @!method auto_source_enabled?
      #   @return [Boolean]
      # @!method customize_enabled?
      #   @return [Boolean]
      # @!method config_catalog_enabled?
      #   @return [Boolean]
      # @!method feeds_cache_max_size
      #   @return [Integer]
      # @!method rate_limit_enabled?
      #   @return [Boolean]
      # @!method rate_limit_max_requests
      #   @return [Integer]
      # @!method rate_limit_window_seconds
      #   @return [Integer]
      # @!method retry_after_timeout_seconds
      #   @return [Integer]
      DEFINITIONS.each { |name, definition| reader(name, definition) }
    end
  end
end
