# frozen_string_literal: true

require 'optparse'

module Html2rss
  module Web
    ##
    # Operator commands: +bin/html2rss-web registry status|add|import-feeds-yml+.
    module CLI # rubocop:disable Metrics/ModuleLength
      USAGE = <<~TEXT
        Usage: bin/html2rss-web registry <command>

          status                              List served feeds and files that failed to load
          add FILE|- [--force]                Validate FILE (or stdin) and serve it, no restart needed
          import-feeds-yml [PATH] [--apply] [--force] [--ephemeral]
                                      Move feeds: entries into the feeds directory (preview unless --apply);
                                      refuses unless the directory is a volume, --ephemeral overrides
      TEXT

      NOT_A_VOLUME = 'the feeds directory is not a volume, so feeds would be lost when the container is ' \
                     'recreated. Add `feeds:/app/data/feeds` (or a bind mount) to the service and recreate it first.'

      module_function

      # @param argv [Array<String>]
      # @param out [IO]
      # @param err [IO]
      # @return [Integer] process exit code
      def run(argv = ARGV, out: $stdout, err: $stderr)
        command, *args = argv
        AppLogger.log_to(err)
        return run_registry(args, out:, err:) if command == 'registry'

        (command.nil? || %w[-h --help help].include?(command) ? out : err).puts USAGE
        command.nil? || %w[-h --help help].include?(command) ? 0 : 1
      end

      # @param args [Array<String>]
      # @param out [IO]
      # @param err [IO]
      # @return [Integer]
      def run_registry(args, out:, err:)
        command, *rest = args
        case command
        when 'status' then status(out:)
        when 'add' then add(rest, out:, err:)
        when 'import-feeds-yml' then import_feeds_yml(rest, out:, err:)
        else usage_error(err, USAGE)
        end
      rescue StandardError => error
        err.puts failure_message(command, error)
        1
      end

      # The one place that maps core +FeedsDirectory+ errors to operator text. Core's messages are already
      # path-free, so they read cleanly as is.
      #
      # @param command [String]
      # @param error [StandardError]
      # @return [String]
      def failure_message(command, error)
        adding = command == 'add'
        return "#{adding ? 'Not added' : "#{command} failed"}: #{error.message}" unless collision?(error)

        "#{adding ? 'Not added' : 'Nothing written'}: #{error.message.delete_suffix('; pass force.')}. " \
          'Re-run with --force to replace.'
      end

      # @param error [StandardError]
      # @return [Boolean]
      def collision?(error) = error.is_a?(Html2rss::FeedsDirectory::IdCollision)

      # @param out [IO]
      # @return [Integer]
      def status(out:)
        snapshot = LocalFeeds.snapshot
        out.puts "Feeds directory: #{LocalFeeds.directory}", *status_lines(snapshot)
        0
      end

      # @param snapshot [LocalFeeds::Snapshot]
      # @return [Array<String>]
      def status_lines(snapshot)
        [*snapshot.configs.keys.map { "ok       #{it}" },
         *snapshot.problems.map { "invalid  #{it.path}: #{it.message}" },
         *shadowed(snapshot).map { "shadowed #{it}: a feeds: entry in the config file serves this name" },
         "#{snapshot.configs.size} served, #{snapshot.problems.size} invalid"]
      end

      # @param snapshot [LocalFeeds::Snapshot]
      # @return [Array<String>] directory feed names that a +feeds:+ entry overrides
      def shadowed(snapshot) = snapshot.names.keys & LocalConfig.feeds.keys.map(&:to_s)

      # @param args [Array<String>] the file (or +-+) and an optional +--force+
      # @param out [IO]
      # @param err [IO]
      # @return [Integer]
      def add(args, out:, err:)
        file = args.find { !it.start_with?('--') }
        return usage_error(err, 'registry add FILE|- [--force]') if file.to_s.strip.empty?

        err.puts "Warning: #{NOT_A_VOLUME}" unless LocalFeeds.own_mount?
        out.puts saved_lines(store(file, force: args.include?('--force'), out:))
        0
      rescue StandardError => error
        err.puts failure_message('add', error)
        1
      end

      # @param file [String] path or +-+ for stdin
      # @param force [Boolean] replace an existing feed with the same id
      # @param out [IO]
      # @return [String] the stored feed id
      def store(file, force:, out:)
        config = LocalFeeds.parse(file == '-' ? $stdin.read : File.read(file))
        id = identify(config, file, out:)
        Html2rss::FeedsDirectory.new(LocalFeeds.directory).save(config, id:, force:)
        id
      end

      # @param id [String]
      # @return [Array<String>]
      def saved_lines(id)
        ["Saved #{id}; it is served at /#{id}.rss without a restart.",
         *("Warning: a feeds: entry named #{id} takes precedence." if LocalConfig.feeds.key?(id.to_sym))]
      end

      # The feed id: +registry.id+, else the channel URL's host and path, else the file name.
      #
      # @param config [Hash{Symbol=>Object}]
      # @param file [String]
      # @param out [IO]
      # @return [String]
      def identify(config, file, out:)
        declared = config.dig(:registry, :id)
        return declared if declared

        id = Html2rss::FeedsDirectory::FeedId.default(config.dig(:channel, :url))
        id = File.basename(file, '.*').downcase.gsub(/[^a-z0-9._-]+/, '-') if id.empty? && file != '-'
        raise Html2rss::InvalidOption, 'The feed needs registry.id or channel.url.' if id.to_s.empty?

        out.puts "No registry.id in the file; using #{id}. Set registry.id to choose another."
        id
      end

      # @param args [Array<String>]
      # @param out [IO]
      # @param err [IO]
      # @return [Integer]
      def import_feeds_yml(args, out:, err:)
        apply = args.delete('--apply')
        ephemeral = args.delete('--ephemeral')
        items = FeedsYmlImport.plan(args.find { !it.start_with?('--') } || LocalConfig.config_path)
        out.puts(*items.map { describe(it) })
        return preview_only(out) unless apply
        return refuse_ephemeral(err) unless ephemeral || LocalFeeds.own_mount?

        apply_import(items, force: args.include?('--force'), out:, err:)
      end

      # @param items [Array<FeedsYmlImport::Item>]
      # @param force [Boolean]
      # @param out [IO]
      # @param err [IO]
      # @return [Integer]
      def apply_import(items, force:, out:, err:)
        out.puts imported_lines(FeedsYmlImport.apply(items, force:), items)
        return 0 unless items.any?(&:invalid?)

        err.puts invalid_left(items)
        1
      end

      # @param items [Array<FeedsYmlImport::Item>]
      # @return [String]
      def invalid_left(items)
        count = items.count(&:invalid?)
        "#{count} invalid feed#{'s were' if count > 1}#{' was' if count == 1} not imported. " \
          "Fix #{count == 1 ? 'it' : 'them'} in the config file, remove the imported entries from feeds:, " \
          'then run the import again.'
      end

      # @param err [IO]
      # @return [Integer]
      def refuse_ephemeral(err)
        err.puts "Nothing written: #{NOT_A_VOLUME} Pass --ephemeral to import anyway."
        1
      end

      # @param out [IO]
      # @return [Integer]
      def preview_only(out)
        out.puts 'Preview only. Re-run with --apply to write.'
        0
      end

      # @param ids [Array<String>]
      # @param items [Array<FeedsYmlImport::Item>]
      # @return [Array<String>]
      def imported_lines(ids, items)
        skipped = items.select(&:skipped?).map(&:key)
        return ['Nothing to import: every feed was skipped and stays in feeds:.'] if ids.empty?

        ["Imported #{ids.size} feeds into #{LocalFeeds.directory}; their old URLs keep working as aliases.",
         *("Skipped #{skipped.join(', ')}: they stay in feeds:, unchanged; see above." if skipped.any?),
         'Remove the imported entries from feeds:; keep the skipped ones.']
      end

      # @param item [FeedsYmlImport::Item]
      # @return [String]
      def describe(item)
        return "  #{item.key}: SKIPPED #{item.skip}" if item.skipped?

        "  #{item.key} -> #{item.id}"
      end

      # @param err [IO]
      # @param usage [String]
      # @return [Integer]
      def usage_error(err, usage)
        err.puts usage.start_with?('Usage') ? usage : "Usage: bin/html2rss-web #{usage}"
        1
      end
    end
  end
end
