# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Moves the +feeds:+ entries of the app config file into the local feeds directory, keeping every feed
    # URL: each feed gets a +registry.id+ (kept, else derived from its channel URL) and its old key as
    # +registry.aliases+. Accounts, headers and stylesheets stay in the file.
    #
    # The file is read as raw text, never through ERB, so evaluated secrets cannot reach the feeds directory.
    # A feed that cannot be imported faithfully is skipped: it stays in +feeds:+, untouched. Skipped are
    # feeds containing ERB tags, feeds whose key cannot be kept as a +registry.aliases+ entry (both keep
    # working there) and invalid feeds (core rejects them in +feeds:+ too, so they are not served until fixed).
    module FeedsYmlImport
      # One feed of the file. +skip+ is nil when the feed is imported, else why it is not; +invalid+ tells
      # whether that reason is a validation error (the feed needs fixing) and not a structural limit.
      Item = Data.define(:key, :config, :skip, :invalid) do
        # @return [String]
        def id = config.dig(:registry, :id).to_s

        # @return [Boolean] whether the feed stays in +feeds:+ and is not imported
        def skipped? = !skip.nil?

        # @return [Boolean] whether the feed is skipped because it does not validate
        def invalid? = invalid
      end

      class << self
        ##
        # @param path [String] the config file holding +feeds:+
        # @return [Array<Item>] one item per feed, in file order
        def plan(path)
          feeds = raw_yaml(path)[:feeds]
          raise ArgumentError, "No feeds: entries found in #{path}" unless feeds.is_a?(Hash) && feeds.any?

          taken = []
          feeds.map { |key, feed| item(key.to_s, feed, taken) }
        end

        ##
        # Writes every non-skipped item or, when one is already stored (without +force+), none: core
        # validates every text, checks collisions and writes all under one lock. Invalid items are skipped.
        #
        # @param items [Array<Item>]
        # @param force [Boolean] replace feeds that already exist
        # @return [Array<String>] the stored ids
        # @raise [Html2rss::FeedsDirectory::IdCollision] when an id exists and +force+ is false
        # :reek:BooleanParameter
        def apply(items, force: false)
          importable = items.reject(&:skipped?)
          return [] if importable.empty?

          texts = importable.map { Html2rss::Config.to_yaml(it.config) }
          Html2rss::FeedsDirectory.new(LocalFeeds.directory).import(texts, force:)
        end

        private

        # @param path [String]
        # @return [Hash{Symbol=>Object}] the file parsed as plain YAML, ERB tags left untouched
        def raw_yaml(path)
          text = File.read(path)
          begin
            LocalFeeds.parse(text).freeze
          rescue Html2rss::FeedsDirectory::InvalidFeed
            raise unless text.include?('<%')

            raise Html2rss::FeedsDirectory::InvalidFeed, 'feeds.yml uses ERB outside feed values; import feeds by hand'
          end
        rescue Errno::ENOENT => error
          raise LocalConfig::NotFound, "Configuration file not found: #{error}"
        end

        # @param key [String]
        # @param feed [Object]
        # @param taken [Array<String>] ids already assigned in this import
        # @return [Item]
        def item(key, feed, taken)
          skip = erb?(key, feed) ? 'contains ERB tags; it stays in feeds: and keeps working' : nil
          config = registered(key, feed, taken)
          skip ||= no_id_reason(feed, config) || unkept_reason(key, config)
          # An invalid feed keeps its id taken, so a later feed's id does not change once it is fixed.
          taken << config.dig(:registry, :id) unless skip
          build(key, config, skip)
        rescue StandardError => error
          Item.new(key:, config: { registry: { id: key } }, skip: skip || invalid_reason(error.message),
                   invalid: skip.nil?)
        end

        # @param key [String]
        # @param config [Hash{Symbol=>Object}]
        # @param skip [String, nil] why the feed cannot be imported, if known
        # @return [Item] skipped as invalid when it does not validate
        def build(key, config, skip)
          error = validation_error(config) unless skip
          Item.new(key:, config:, skip: error ? invalid_reason(error) : skip, invalid: !error.nil?)
        end

        # @param message [String]
        # @return [String]
        def invalid_reason(message) = "invalid, #{message}; it stays in feeds: and is not served until fixed"

        # @param key [String]
        # @param feed [Object]
        # @return [Boolean]
        def erb?(key, feed) = [key, feed].to_yaml.include?('<%')

        # @param feed [Object]
        # @param config [Hash{Symbol=>Object}]
        # @return [String, nil] why a feed without its own +registry.id+ has no usable derived id
        def no_id_reason(feed, config)
          return if feed.is_a?(Hash) && feed.dig(:registry, :id)

          Html2rss::FeedsDirectory::Feed.valid_id!(config.dig(:registry, :id).to_s)
          nil
        rescue Html2rss::FeedsDirectory::InvalidId
          'no usable id can be derived; it stays in feeds: and keeps working'
        end

        # @param key [String]
        # @param config [Hash{Symbol=>Object}]
        # @return [String, nil] why the old URL +/<key>+ would stop resolving after an import
        def unkept_reason(key, config)
          id = config.dig(:registry, :id).to_s
          return if key == id || Array(config.dig(:registry, :aliases)).include?(key)

          'key cannot be kept as a registry alias; it stays in feeds: and keeps working'
        end

        # @param key [String]
        # @param feed [Object]
        # @param taken [Array<String>]
        # @return [Hash{Symbol=>Object}]
        def registered(key, feed, taken)
          return { registry: { id: key } } unless feed.is_a?(Hash)

          registry = feed[:registry] || {}
          id = registry[:id] || derived_id(feed, key, taken)
          aliases = registry[:aliases] || (alias_usable?(key, id) ? [key] : [])
          feed.merge(registry: registry.merge(id:, aliases:).reject { |_, value| value == [] })
        end

        # The channel-URL id, unless another feed of this import already took it.
        #
        # @param feed [Hash]
        # @param key [String]
        # @param taken [Array<String>]
        # @return [String]
        def derived_id(feed, key, taken)
          id = Html2rss::FeedsDirectory::FeedId.default(feed.dig(:channel, :url))
          id.empty? || taken.include?(id) ? key : id
        end

        # @param key [String]
        # @param id [String]
        # @return [Boolean] whether the old key can resolve as +registry.aliases+
        def alias_usable?(key, id) = key != id && Html2rss::Config::Validator.registry_alias?(key)

        # @param config [Hash{Symbol=>Object}]
        # @return [String, nil]
        def validation_error(config)
          LocalFeeds.validate!(config)
          nil
        rescue StandardError => error
          error.message
        end
      end
    end
  end
end
