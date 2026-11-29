# frozen_string_literal: true

require 'erb'
require 'fileutils'
require 'tmpdir'
require 'yaml'

module Html2rss
  module Web
    module Registry
      ##
      # Migrates a pre-registry +config/feeds.yml+ into the +local+ registry bundle.
      #
      # Splits the +feeds:+ map into single-feed YAML, gives each feed a +registry.id+
      # (kept, else derived like core +Html2rss::Registry::LocalBundle::FeedId.default+:
      # URL host plus path, lowercased) and a +directory.title+, and keeps the old
      # feed key as +registry.aliases+ so existing feed URLs still resolve. Settings
      # the registry cannot carry (extra accounts, stylesheets, headers) become warnings.
      module FeedsYmlImport
        KEPT_ACCOUNTS = %w[admin health-check].freeze

        ##
        # Outcome of a successful {.call}: ids added, bundle path, operator warnings.
        Result = Data.define(:ids, :path, :warnings)

        class << self
          ##
          # @param path [String] path to the old +feeds.yml+
          # @return [Result]
          def call(path)
            document = load_document(path)
            feeds = document[:feeds]
            raise Errors::LoadError, "No feeds: map found in #{path}" unless feeds.is_a?(Hash) && !feeds.empty?

            yaml_by_key, skipped = split(feeds)
            added = add_feeds!(yaml_by_key)
            Result.new(ids: added.ids, path: added.path, warnings: warnings(document) + alias_warnings(skipped))
          end

          ##
          # Warnings for settings in a legacy document that the registry does not carry.
          #
          # @param document [Hash{Symbol => Object}]
          # @return [Array<String>]
          def warnings(document)
            [extra_accounts_warning(document), chrome_warning(document, :stylesheets, 'Stylesheets'),
             chrome_warning(document, :headers, 'Headers')].compact
          end

          private

          # @param path [String]
          # @return [Hash{Symbol => Object}]
          def load_document(path)
            raise Errors::LoadError, "File not found: #{path}" unless File.file?(path)

            rendered = ERB.new(File.read(path), trim_mode: '-').result
            document = YAML.safe_load(rendered, symbolize_names: true, aliases: true)
            raise Errors::LoadError, "Invalid YAML in #{path}" unless document.is_a?(Hash)

            document
          end

          ##
          # The one place that writes into the local bundle; swap for core
          # +LocalBundle#import(yaml_texts, force: true)+ once a released core has it.
          #
          # @param yaml_by_key [Hash{String => String}]
          # @return [LocalBundle::Result]
          def add_feeds!(yaml_by_key)
            Dir.mktmpdir('feeds-yml-import') do |dir|
              yaml_by_key.each { |key, yaml| File.write(File.join(dir, "#{key}.yml"), yaml) }
              LocalBundle.add!(dir)
            end
          end

          # @param feeds [Hash{Symbol => Hash}]
          # @return [Array(Hash{String => String}, Array<String>)] old feed key => single-feed YAML,
          #   and the old keys that cannot serve as +registry.aliases+
          def split(feeds)
            skipped = []
            yamls = feeds.to_h do |key, feed|
              skipped << key.to_s unless alias_usable?(key.to_s)
              [key.to_s, YAML.dump(registered(key.to_s, feed))]
            end
            [yamls, skipped]
          end

          # @param key [String]
          # @return [Boolean] whether +key+ passes the core +registry.id+ format
          def alias_usable?(key) = key.match?(Html2rss::Config::Validator::REGISTRY_ID_FORMAT)

          # @param skipped [Array<String>]
          # @return [Array<String>]
          def alias_warnings(skipped)
            return [] if skipped.empty?

            ['Old feed keys not usable as registry aliases (lowercase letters, digits, . _ / - only): ' \
             "#{skipped.join(', ')}. Their old feed URLs will not resolve; subscribers need the new id."]
          end

          # @param key [String]
          # @param feed [Hash{Symbol => Object}]
          # @return [Hash{String => Object}]
          def registered(key, feed)
            raise Errors::LoadError, "Feed '#{key}' is not a map" unless feed.is_a?(Hash)

            registry = registry_for(key, feed)
            title = feed.dig(:directory, :title) || feed.dig(:channel, :title) || registry[:id]
            deep_stringify(feed.merge(registry:, directory: (feed[:directory] || {}).merge(title:)))
          end

          # @param key [String]
          # @param feed [Hash{Symbol => Object}]
          # @return [Hash{Symbol => Object}] +id+ kept or derived, old key kept as an alias
          def registry_for(key, feed)
            registry = feed[:registry] || {}
            derived = default_id(feed.dig(:channel, :url))
            id = registry[:id] || (derived.empty? ? key : derived)
            aliases = registry[:aliases] || (key == id || !alias_usable?(key) ? [] : [key])
            registry.merge(id:, aliases:)
          end

          ##
          # Mirrors +Html2rss::Registry::LocalBundle::FeedId.default+ (core,
          # lib/html2rss/registry/local_bundle/feed_id.rb).
          #
          # @param url [String, nil]
          # @return [String] empty when the URL has no host
          def default_id(url)
            uri = URI.parse(url.to_s)
            slug = "#{uri.host}#{uri.path}".downcase.gsub(%r{[^a-z0-9._/-]+}, '-').squeeze('/')
            slug.gsub(%r{\A[/.-]+|[/.-]+\z}, '')
          rescue URI::InvalidURIError
            ''
          end

          # @param value [Object]
          # @return [Object]
          def deep_stringify(value)
            case value
            when Hash then value.to_h { |key, inner| [key.to_s, deep_stringify(inner)] }
            when Array then value.map { deep_stringify(it) }
            else value
            end
          end

          # @param document [Hash{Symbol => Object}]
          # @return [String, nil]
          def extra_accounts_warning(document)
            names = Array(document.dig(:auth, :accounts)).filter_map { it[:username].to_s }
            extra = names - KEPT_ACCOUNTS
            return if extra.empty?

            "Accounts not migrated: #{extra.join(', ')}. Only admin (HTML2RSS_ACCESS_TOKEN) and health-check " \
              '(HEALTH_CHECK_TOKEN) exist now, and per-account allowed_urls is no longer supported. ' \
              'Clients using those tokens must switch to the admin token or stop.'
          end

          # Warns only when the old value differs from the built-in {Feeds::FeedChrome} default.
          #
          # @param document [Hash{Symbol => Object}]
          # @param key [Symbol] +:stylesheets+ or +:headers+
          # @param label [String]
          # @return [String, nil]
          def chrome_warning(document, key, label)
            old = document[key]
            old = old.transform_keys(&:to_s) if old.is_a?(Hash)
            return if old.nil? || old == Feeds::FeedChrome.public_send(key)

            "#{label} differ from the built-in defaults and were not migrated. " \
              "Add `#{key}:` to each feed YAML that needs them (the registry accepts it per feed)."
          end
        end
      end
    end
  end
end
