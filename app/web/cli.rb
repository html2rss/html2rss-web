# frozen_string_literal: true

require 'optparse'

module Html2rss
  module Web
    ##
    # Operator commands: +html2rss-web registry status|add|import-feeds-yml+.
    module CLI # rubocop:disable Metrics/ModuleLength
      USAGE = <<~TEXT
        Usage: html2rss-web registry <command>

          status                              List served feeds and files that failed to load
          add FILE|- [--force]                Validate FILE (or stdin) and serve it, no restart needed
          import-feeds-yml [PATH] [--apply] [--force]
                                      Move feeds: entries into the feeds directory (preview unless --apply)
      TEXT

      module_function

      # @param argv [Array<String>]
      # @param out [IO]
      # @param err [IO]
      # @return [Integer] process exit code
      def run(argv = ARGV, out: $stdout, err: $stderr)
        command, *args = argv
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

      # Core's +StorageError+ message is already path-free, so it reads cleanly as is.
      #
      # @param command [String]
      # @param error [StandardError]
      # @return [String]
      def failure_message(command, error)
        return "#{command} failed: #{error.message}" unless error.is_a?(Html2rss::FeedsDirectory::IdCollisionError)

        "Nothing written: #{error.message.delete_suffix('; pass force.')}. Re-run with --force to replace."
      end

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

        out.puts saved_lines(store(file, force: args.include?('--force'), out:))
        0
      rescue Html2rss::FeedsDirectory::IdCollisionError => error
        err.puts "Not added: #{error.message.delete_suffix('; pass force.')}. Re-run with --force to replace it."
        1
      rescue StandardError => error
        err.puts "Not added: #{error.message}"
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
        items = FeedsYmlImport.plan(args.find { !it.start_with?('--') } || LocalConfig.config_path)
        out.puts(*items.map { describe(it) })
        return preview_only(out) unless apply
        return import_failed(err, items) if items.any?(&:error)

        out.puts imported_lines(FeedsYmlImport.apply(items, force: args.include?('--force')))
        0
      end

      # @param out [IO]
      # @return [Integer]
      def preview_only(out)
        out.puts 'Preview only. Re-run with --apply to write.'
        0
      end

      # @param ids [Array<String>]
      # @return [Array<String>]
      def imported_lines(ids)
        ["Imported #{ids.size} feeds into #{LocalFeeds.directory}.",
         'Remove the feeds: key from the config file when you are done; the old URLs keep working.']
      end

      # @param item [FeedsYmlImport::Item]
      # @return [String]
      def describe(item)
        return "  #{item.key}: INVALID #{item.error}" if item.error

        note = item.url_kept? ? '' : " (old URL /#{item.key} will not resolve: key is not a valid alias)"
        "  #{item.key} -> #{item.id}#{note}"
      end

      # @param err [IO]
      # @param items [Array<FeedsYmlImport::Item>]
      # @return [Integer]
      def import_failed(err, items)
        err.puts "Nothing written: #{items.count(&:error)} feed(s) are invalid. Fix them in the config file first."
        1
      end

      # @param err [IO]
      # @param usage [String]
      # @return [Integer]
      def usage_error(err, usage)
        err.puts usage.start_with?('Usage') ? usage : "Usage: html2rss-web #{usage}"
        1
      end
    end
  end
end
