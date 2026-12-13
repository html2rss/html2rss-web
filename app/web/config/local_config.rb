# frozen_string_literal: true

require 'erb'
require 'yaml'
begin
  require 'html2rss/configs'
rescue LoadError => error
  warn "[html2rss-web] Failed to load 'html2rss/configs': #{error.message}"
  raise
end

module Html2rss
  module Web
    ##
    # Loads and normalizes feed configuration from disk.
    #
    # Keeping lookup/defaulting here gives the rest of the app one predictable
    # config shape instead of repeating file parsing and fallback logic.
    module LocalConfig
      @mutex = Mutex.new
      @snapshot = nil

      ##
      # raised when the local config wasn't found
      class NotFound < RuntimeError; end
      ##
      # raised when the local config shape is invalid
      class InvalidConfig < RuntimeError; end
      FEED_EXTENSION_PATTERN = /\.(json|rss|xml)\z/
      EMBEDDED_FEED_NAME_PATTERN = %r{\A[^/]+/.+\z}

      # Path to the operator's app configuration file.
      CONFIG_FILE = 'config/config.yml'
      # Former name of {CONFIG_FILE}, still read when {CONFIG_FILE} is absent.
      LEGACY_CONFIG_FILE = 'config/feeds.yml'
      # Defaults shipped in the image, read when the operator provides neither file.
      DEFAULT_CONFIG_FILE = 'config/defaults.yml'

      class << self
        ##
        # @param name [String, Symbol, #to_sym]
        # @return [Hash<Symbol, Any>]
        def find(name)
          normalized_name = normalize_name(name)
          config_hash = local_feed_config(normalized_name) || LocalFeeds.find(normalized_name) ||
                        embedded_feed_config(normalized_name)
          raise NotFound, "Did not find local feed config at '#{normalized_name}'" unless config_hash

          config_hash
        end

        ##
        # @return [Hash<Symbol, Any>]
        def feeds
          snapshot.feeds.transform_values { |feed| ConfigSnapshot.deep_dup(feed.raw) }
        end

        ##
        # @return [String] the first existing of {CONFIG_FILE}, {LEGACY_CONFIG_FILE}, {DEFAULT_CONFIG_FILE}
        def config_path = [CONFIG_FILE, LEGACY_CONFIG_FILE, DEFAULT_CONFIG_FILE].find { File.file?(it) } || CONFIG_FILE

        ##
        # @return [Hash<Symbol, Any>]
        def global
          ConfigSnapshot.deep_dup(snapshot.global)
        end

        ##
        # @return [ConfigSnapshot::Snapshot]
        def snapshot
          @mutex.synchronize { @snapshot ||= load_snapshot }
        end

        ##
        # Reparses the current config file without touching memoized runtime
        # state. Health checks use this path so config drift shows up without
        # forcing live request handlers onto a reload path.
        #
        # @param path [String] defaults to {config_path}
        # @return [Hash<Symbol, Any>]
        def load_yaml(path = config_path)
          template = File.read(path)
          YAML.safe_load(ERB.new(template, trim_mode: '-').result, symbolize_names: true).freeze
        rescue Errno::ENOENT => error
          raise NotFound, "Configuration file not found: #{error}"
        end

        ##
        # Reparses and normalizes the current config file without mutating the
        # memoized runtime snapshot.
        #
        # @return [ConfigSnapshot::Snapshot]
        def load_snapshot
          ConfigSnapshot.load(load_yaml)
        rescue KeyError, TypeError, ArgumentError => error
          raise InvalidConfig, "Invalid local config: #{error}"
        end

        ##
        # @param reason [String]
        # @return [void]
        def reload!(reason: 'manual')
          @mutex.synchronize { @snapshot = nil }
          Observability.success('cache.lifecycle', component: 'local_config', event: 'reload', reason:)
        end

        private

        # @param normalized_name [String]
        # @return [Hash{Symbol=>Object}, nil]
        def local_feed_config(normalized_name)
          config = snapshot.feeds[normalized_name.to_sym]
          return nil unless config

          ConfigSnapshot.deep_dup(config.raw)
        end

        # @param normalized_name [String]
        # @return [Hash{Symbol=>Object}, nil]
        def embedded_feed_config(normalized_name)
          return nil unless normalized_name.match?(EMBEDDED_FEED_NAME_PATTERN)

          ConfigSnapshot.deep_dup(::Html2rss::Configs.find_by_name(normalized_name))
        rescue ::Html2rss::Configs::ConfigNotFound
          nil
        end

        # @param name [String, Symbol, #to_s]
        # @return [String] path without feed extension for feed lookup.
        def normalize_name(name)
          name.to_s.delete_prefix('/').sub(FEED_EXTENSION_PATTERN, '')
        end
      end
    end
  end
end
