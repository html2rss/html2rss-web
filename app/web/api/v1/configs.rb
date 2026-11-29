# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Public config catalog endpoint for feed directory clients.
        module Configs
          CATALOG_VERSION = 2

          class << self
            ##
            # @param _router [Roda::RodaRequest]
            # @return [Hash{Symbol => Object}]
            def index(_router)
              entries, duration_ms = build_entries
              emit_success(entries.size, duration_ms)
              success_payload(entries)
            rescue Html2rss::Registry::CatalogBuilder::MissingDirectoryTitle => error
              emit_failure(error)
              raise
            end

            private

            def build_entries
              started = monotonic_now
              entries = Registry::Index.current.catalog_rows.map { |row| catalog_entry(row) }
              duration_ms = ((monotonic_now - started) * 1000).round
              [entries, duration_ms]
            end

            def catalog_entry(row)
              Catalog::Entry.from_hash(row, last_result: Feeds::LastResults[row.fetch(:id)])
            end

            def monotonic_now
              Process.clock_gettime(Process::CLOCK_MONOTONIC)
            end

            def emit_success(count, duration_ms)
              Observability.success('catalog.build', count:, duration_ms:)
            end

            def emit_failure(error)
              Observability.emit(event_name: 'catalog.build', outcome: 'failure', level: :warn,
                                 details: { reason: error.message })
            end

            def success_payload(entries)
              Response.success(
                data: { configs: entries.map(&:to_h) },
                meta: {
                  total: entries.size,
                  catalog_version: CATALOG_VERSION,
                  starters: Catalog::Starters.pick(entries)
                }
              )
            end
          end
        end
      end
    end
  end
end
