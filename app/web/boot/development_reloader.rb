# frozen_string_literal: true

module Html2rss
  module Web
    module Boot
      ##
      # Development-only rack wrapper that reloads Zeitwerk-managed code when
      # application files change.
      class DevelopmentReloader
        WATCH_GLOBS = [
          'app/**/*.rb',
          'app.rb',
          'config/**/*.rb',
          'config/**/*.yml',
          'config.ru'
        ].freeze

        # @param loader [Zeitwerk::Loader]
        # @param app_provider [#call]
        def initialize(loader:, app_provider:)
          @loader = loader
          @app_provider = app_provider
          @latest_mtime = current_mtime
          @reload_mutex = Mutex.new
        end

        # @param env [Hash]
        # @return [Array<(Integer, Hash, #each)>]
        def call(env)
          app = @reload_mutex.synchronize do
            reload_if_needed
            @app_provider.call
          end

          app.call(env)
        end

        private

        # @return [void]
        def reload_if_needed
          mtime = current_mtime
          return unless mtime > @latest_mtime

          @loader.reload
          reset_runtime_caches!
          @latest_mtime = mtime
        end

        # Newest mtime of the watched files; files that vanish between glob and stat (editor atomic saves) are skipped.
        #
        # @return [Time]
        def current_mtime
          watched_files.filter_map { File.mtime(it) if File.file?(it) }.max || Time.at(0)
        end

        # @return [Array<String>]
        def watched_files
          WATCH_GLOBS.flat_map { |pattern| Dir[File.expand_path("../../../#{pattern}", __dir__)] }
        end

        # @return [void]
        def reset_runtime_caches!
          LocalConfig.reload!(reason: 'code_reload')
          AccountManager.reload!(reason: 'code_reload')
        end
      end
    end
  end
end
