# frozen_string_literal: true

module Html2rss
  module Web
    module Feeds
      ##
      # Shared synchronous feed service around the html2rss gem.
      module Service
        class << self
          # Refreshes accept the last good copy when the refetch fails with a server error; creation never does,
          # because its preview must describe the scrape that just ran.
          #
          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param extract [Proc, nil] block that runs the scrape itself and replaces core's +feed_result+
          # @yieldparam config [Hash{Symbol=>Object}] the generator input
          # @yieldreturn [Html2rss::FeedResult] the scrape, or it raises as {Html2rss.feed_result} would
          # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
          def call(resolved_source, &extract)
            Cache.fetch(resolved_source.cache_key, ttl_seconds: resolved_source.ttl_seconds,
                                                   stale_if_error: resolved_source.purpose == 'refresh') do
              result = scrape_result(resolved_source, extract)
              record_directory_last_result(resolved_source, result)
              result
            end
          end

          private

          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param extract [#call, nil] the caller's scrape; core's +feed_result+ without one
          # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
          def scrape_result(resolved_source, extract)
            config = GeneratorInput.with_caller(resolved_source.generator_input, resolved_source.purpose)
            feed = extract ? extract.call(config) : Html2rss.feed_result(config, request_id: RequestContext.request_id)
            payload = payload_for(resolved_source, feed_result: feed)
            return render_result(:ok, resolved_source, payload:) unless feed.empty?

            render_result(
              :empty, resolved_source,
              decision: ErrorClassifier::Decisions::EXTRACTION_EMPTY, payload:, empty_reason: 'feed_empty'
            )
          rescue StandardError => error
            failure_result(error, resolved_source)
          end

          # Records only static scrapes whose request params match directory defaults.
          # Cache hits never reach this path (see {#call}).
          #
          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
          # @return [void]
          def record_directory_last_result(resolved_source, result)
            return unless resolved_source.source_kind == :static
            return unless DirectoryParams.match?(
              resolved_source.directory_defaults,
              resolved_source.request_params
            )

            LastResults.record(resolved_source.feed_name, result)
          end

          # Client errors (status below 500) render as empty with the decision's reason; others as error.
          # decision.status owns the body; decision.cacheable owns Cache.fetch write.
          #
          # @param error [StandardError]
          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
          def failure_result(error, resolved_source)
            decision = ErrorClassifier.classify(error)
            empty = !decision.server_error?
            fields = { decision:, error_message: error.message, error_class: error.class.name,
                       diagnostics: ErrorClassifier::Diagnostics.from_error(error) }
            fields = fields.merge(payload: payload_for(resolved_source), empty_reason: decision.empty_reason) if empty
            render_result(empty ? :empty : :error, resolved_source, **fields)
          end

          # @param status [Symbol]
          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param fields [Hash{Symbol=>Object}]
          # @return [Html2rss::Web::Feeds::Contracts::RenderResult]
          def render_result(status, resolved_source, **fields)
            Contracts::RenderResult.new(
              status:, ttl_seconds: resolved_source.ttl_seconds, cache_key: resolved_source.cache_key, **fields
            )
          end

          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param feed_result [Html2rss::FeedResult, nil]
          # @return [Html2rss::Web::Feeds::Contracts::RenderPayload]
          def payload_for(resolved_source, feed_result: nil)
            Contracts::RenderPayload.new(
              feed: feed_result,
              site_title: site_title_for(resolved_source, feed_result:),
              url: resolved_source.url
            )
          end

          # Prefers gem channel title, then the URL-derived title, then the URL string.
          #
          # @param resolved_source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
          # @param feed_result [Html2rss::FeedResult, nil]
          # @return [String]
          def site_title_for(resolved_source, feed_result:)
            channel_title = feed_result&.channel_title
            return channel_title unless channel_title.to_s.empty?

            Url.for_channel(resolved_source.url)&.channel_titleized || resolved_source.url.to_s
          rescue Html2rss::InvalidUrl
            resolved_source.url
          end
        end
      end
    end
  end
end
