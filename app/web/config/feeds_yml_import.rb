# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Moves the +feeds:+ entries of the app config file into the local feeds directory, keeping every feed
    # URL: each feed gets a +registry.id+ (kept, else derived from its channel URL) and its old key as
    # +registry.aliases+. Accounts, headers and stylesheets stay in the file.
    module FeedsYmlImport
      # One feed to import. +error+ is nil when the feed can be stored.
      Item = Data.define(:key, :config, :error) do
        # @return [String]
        def id = config.dig(:registry, :id).to_s

        # @return [Boolean] whether the old URL +/<key>+ still resolves after the import
        def url_kept? = key == id || Array(config.dig(:registry, :aliases)).include?(key)
      end

      class << self
        ##
        # @param path [String] the config file holding +feeds:+
        # @return [Array<Item>] one item per feed, in file order
        def plan(path)
          feeds = LocalConfig.load_yaml(path)[:feeds]
          raise ArgumentError, "No feeds: entries found in #{path}" unless feeds.is_a?(Hash) && feeds.any?

          taken = []
          feeds.map { |key, feed| item(key.to_s, feed, taken) }
        end

        ##
        # Writes every item or, when one is invalid or already stored (with +existing: :refuse+), none.
        #
        # @param items [Array<Item>]
        # @param existing [Symbol] +:refuse+ or +:replace+ for feeds that already exist
        # @return [Array<String>] the stored ids
        # @raise [ArgumentError] when an item is invalid or an id exists and is not to be replaced
        def apply(items, existing: :refuse)
          invalid = items.select(&:error)
          raise ArgumentError, invalid.map { "#{it.key}: #{it.error}" }.join('; ') if invalid.any?

          refuse_existing!(items) if existing == :refuse
          directory = Html2rss::FeedsDirectory.new(LocalFeeds.directory)
          items.map { |item| directory.save(item.config, id: item.id, force: true).id }
        end

        private

        # @param items [Array<Item>]
        # @raise [ArgumentError] naming the ids that already have a feed file
        def refuse_existing!(items)
          root = LocalFeeds.directory
          taken = items.map(&:id).select { File.exist?(File.join(root, Html2rss::FeedsDirectory::Feed.path(it))) }
          return if taken.empty?

          raise ArgumentError, "#{taken.join(', ')} already exist in the feeds directory; pass --force to replace"
        end

        # @param key [String]
        # @param feed [Object]
        # @param taken [Array<String>] ids already assigned in this import
        # @return [Item]
        def item(key, feed, taken)
          config = registered(key, feed, taken)
          taken << config.dig(:registry, :id)
          Item.new(key:, config:, error: validation_error(config))
        rescue StandardError => error
          Item.new(key:, config: { registry: { id: key } }, error: error.message)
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
        def alias_usable?(key, id) = key != id && Html2rss::Config::Validator.registry_id?(key)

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
