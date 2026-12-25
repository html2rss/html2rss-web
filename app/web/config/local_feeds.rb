# frozen_string_literal: true

require 'yaml'

module Html2rss
  module Web
    ##
    # Reads the local feeds directory: one YAML file per feed under +<dir>/configs/+, written by
    # +html2rss-web registry add+ (core +FeedsDirectory+) or placed by hand.
    #
    # Each file is isolated: it is read once, parsed from those same bytes, validated, and its failure
    # is recorded as a {Problem} without touching the other feeds. A directory fingerprint (paths, mtimes,
    # sizes) is checked at most once per {CHECK_INTERVAL}, so added, changed and removed files are served
    # without a restart and lookups in between do no filesystem scan.
    module LocalFeeds # rubocop:disable Metrics/ModuleLength
      # Environment variable naming the feeds directory.
      DIRECTORY_ENV = 'HTML2RSS_FEEDS_DIR'
      # Directory used when {DIRECTORY_ENV} is unset.
      DEFAULT_DIRECTORY = 'data/feeds'
      # Feed files live below this subdirectory (the core feeds directory layout).
      CONFIGS_DIR = 'configs'
      # A feed file that could not be served.
      Problem = Data.define(:path, :message)
      # Seconds between directory scans.
      CHECK_INTERVAL = 1.0
      # Parsed directory state: +configs+ maps +registry.id+ to config, +names+ maps every served name (id or
      # alias) to its id.
      Snapshot = Data.define(:fingerprint, :configs, :names, :problems)

      @mutex = Mutex.new
      @snapshot = nil
      @checked_at = nil

      class << self
        ##
        # @return [String] absolute feeds directory
        def directory = File.expand_path(ENV.fetch(DIRECTORY_ENV, DEFAULT_DIRECTORY))

        ##
        # Whether the feeds directory is its own mount (a volume or bind mount) rather than a part of the
        # container's writable layer, which is lost when the container is recreated.
        #
        # @param dir [String]
        # @return [Boolean]
        def own_mount?(dir = directory)
          File.stat(dir).dev != File.stat(File.dirname(dir)).dev
        rescue SystemCallError
          false
        end

        ##
        # @param name [String] feed name from the URL: a +registry.id+ or one of its +registry.aliases+
        # @return [Hash{Symbol=>Object}, nil] a copy of the feed config
        def find(name)
          current = snapshot
          id = current.names[name.to_s]
          id && ConfigSnapshot.deep_dup(current.configs.fetch(id))
        end

        ##
        # Raises unless +config+ may be stored in the feeds directory. Core owns the rules (a usable
        # +registry.id+, no local files, a valid config). +directory.title+ is optional: untitled feeds are
        # served and only left out of the catalog.
        #
        # @param config [Hash{Symbol=>Object}]
        # @return [Hash{Symbol=>Object}] +config+
        # @raise [Html2rss::InvalidOption] naming what is wrong
        def validate!(config)
          feed = Html2rss::FeedsDirectory::Feed
          id = config.dig(:registry, :id).to_s
          raise Html2rss::FeedsDirectory::InvalidId, 'registry.id is required' if id.empty?

          feed.valid_id!(id)
          feed.validate!(config)
          config
        end

        ##
        # @param text [String] a feed's YAML
        # @return [Hash{Symbol=>Object}]
        # @raise [Html2rss::FeedsDirectory::InvalidFeed] unless the text is a YAML mapping
        def parse(text)
          config = YAML.safe_load(text, symbolize_names: true)
          return config if config.is_a?(Hash)

          raise Html2rss::FeedsDirectory::InvalidFeed, 'A feed config must be a YAML mapping.'
        rescue Psych::Exception => error
          raise Html2rss::FeedsDirectory::InvalidFeed, "Feed config is not readable YAML: #{error.message}"
        end

        ##
        # @return [Hash{String=>Hash{Symbol=>Object}}] copies of every valid feed config by +registry.id+
        def configs = snapshot.configs.transform_values { ConfigSnapshot.deep_dup(it) }

        ##
        # @return [Snapshot] the current state, re-read when the directory changed since the last scan
        def snapshot
          @mutex.synchronize do
            current = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            if stale?(@snapshot, @checked_at, current)
              fingerprint = fingerprint_of(directory)
              @snapshot = load_snapshot(fingerprint) unless @snapshot&.fingerprint == fingerprint
              @checked_at = current
            end
            @snapshot
          end
        end

        ##
        # @return [void]
        def reload! = @mutex.synchronize { @snapshot = nil }

        private

        # @return [Boolean] whether the directory must be scanned again: no snapshot, another directory, or
        #   {CHECK_INTERVAL} elapsed since the last scan
        def stale?(snapshot, checked_at, current)
          snapshot.nil? || snapshot.fingerprint.first != directory || current - checked_at >= CHECK_INTERVAL
        end

        # @param root [String]
        # @return [Array<Array(String, Integer, Integer)>] path, mtime and size of every feed file
        def fingerprint_of(root)
          [root, *feed_paths(root).filter_map { file_state(it) }]
        end

        # @param root [String]
        # @return [Array<String>] sorted feed file paths
        def feed_paths(root) = Dir.glob(File.join(root, CONFIGS_DIR, '**', '*.yml'))

        # @param path [String]
        # @return [Array(String, Integer, Integer), nil]
        def file_state(path)
          stat = File.stat(path)
          [path, (stat.mtime.to_i * 1_000_000_000) + stat.mtime.nsec, stat.size]
        rescue SystemCallError
          nil
        end

        # @param fingerprint [Array]
        # @return [Snapshot]
        def load_snapshot(fingerprint)
          root = fingerprint.first
          problems = []
          loaded = fingerprint.drop(1).filter_map { |path, *| read_feed(root, path, problems) }
          configs = index_by_id(loaded, root, problems)
          Snapshot.new(fingerprint:, configs:, names: names_for(configs), problems: problems.freeze).tap { report(it) }
        end

        # @param root [String]
        # @param path [String]
        # @param problems [Array<Problem>]
        # @return [Array(String, Hash{Symbol=>Object}), nil] path and validated config
        def read_feed(root, path, problems)
          [path, validated(read_inside(root, path))]
        rescue StandardError => error
          problems << Problem.new(path: relative(root, path), message: error.message)
          nil
        end

        # Resolves symlinks, refuses a file that leaves the feeds directory, and reads the file once.
        #
        # @param root [String]
        # @param path [String]
        # @return [String] the file's content
        def read_inside(root, path)
          real_root = File.realpath(root)
          real = File.realpath(path)
          raise ArgumentError, 'resolves outside the feeds directory' unless real.start_with?("#{real_root}/")

          File.read(real)
        end

        # @param text [String]
        # @return [Hash{Symbol=>Object}]
        def validated(text) = validate!(parse(text))

        # @param loaded [Array<Array(String, Hash)>]
        # @param root [String]
        # @param problems [Array<Problem>]
        # @return [Hash{String=>Hash{Symbol=>Object}}] first file wins a duplicate +registry.id+
        def index_by_id(loaded, root, problems)
          loaded.each_with_object({}) do |(path, config), configs|
            id = config.dig(:registry, :id)
            if configs.key?(id)
              problems << Problem.new(path: relative(root, path), message: "duplicate registry.id #{id}")
            else
              configs[id] = config
            end
          end
        end

        # Ids outrank aliases; for two aliases the first id in sort order wins.
        #
        # @param configs [Hash{String=>Hash}]
        # @return [Hash{String=>String}]
        def names_for(configs)
          names = configs.keys.to_h { [it, it] }
          configs.each do |id, config|
            Array(config.dig(:registry, :aliases)).each { names[it] ||= id }
          end
          names
        end

        # @param snapshot [Snapshot]
        # @return [void]
        def report(snapshot)
          snapshot.problems.each do |problem|
            Observability.failure('feeds.local.invalid', path: problem.path, error: problem.message)
          end
        end

        # @param root [String]
        # @param path [String]
        # @return [String]
        def relative(root, path) = path.delete_prefix("#{root}/")
      end
    end
  end
end
