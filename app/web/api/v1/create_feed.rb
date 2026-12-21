# frozen_string_literal: true

require 'time'

module Html2rss
  module Web
    module Api
      module V1
        ##
        # Creates stable feed records from authenticated API requests.
        module CreateFeed
          FEED_ATTRIBUTE_KEYS = %i[id name url feed_token public_url json_public_url created_at updated_at].freeze

          class << self
            # Creates a feed and returns a normalized API success payload.
            #
            # @param request [Rack::Request] HTTP request with auth context.
            # @return [Hash{Symbol=>Object}] API response payload.
            def call(request)
              params = nil
              account = require_account(request)
              params = Input.call(request, account)
              feed_data, preview = create_feed(params, account)

              emit_create(status: :success, details: { url: params.url })
              Response.success(response: request.response, status: 201,
                               data: { feed: feed_attributes(feed_data), preview: }, meta: { created: true })
            rescue StandardError => error
              emit_create(status: :failure, details: create_failure_details(error, params))
              raise
            end

            private

            def require_account(request)
              account = Auth.authenticate(request)
              raise UnauthorizedError unless account

              account
            end

            # Extracts via {Feeds::Service} before minting so create and serve share one expansion path. That one
            # scrape also fills the result page's preview, so the page makes no request of its own.
            #
            # @param params [Html2rss::Web::Api::V1::FeedMetadata::CreateParams]
            # @param account [Hash]
            # @return [Array(Html2rss::Web::Api::V1::FeedMetadata::Metadata, Hash{Symbol=>Object})] the feed and
            #   its {Customize::Preview.created} preview
            def create_feed(params, account)
              raise AutoSourceDisabledError unless Flags.auto_source_enabled?

              feed_token = mint_token(params, account)
              result, run = scrape(resolved_source_for(feed_token))
              ensure_extractable!(result)
              name = resolve_feed_name(params.name, result, params.url)
              [FeedMetadata.build(account:, name:, url: params.url, feed_token:),
               Customize::Preview.created(result.payload.feed, run)]
            end

            # With Customize on, core's +test+ runs the one extraction (its quality report feeds the preview);
            # the scrape it carries is what {Feeds::Service} caches and serves, so creating costs no second run.
            #
            # @param source [Html2rss::Web::Feeds::Contracts::ResolvedSource]
            # @return [Array(Html2rss::Web::Feeds::Contracts::RenderResult, Html2rss::Curation::Test::Result, nil)]
            #   the result, and the run, which is nil without Customize or when the feed cache answered
            def scrape(source)
              return [Feeds::Service.call(source), nil] unless Flags.customize_enabled?

              run = nil
              result = Feeds::Service.call(source) do |config|
                run = Customize::Preview.extract(config)
                served_feed(run, config)
              end
              [result, run]
            end

            # The scrape a +test+ run carries, or the failure +Html2rss.feed_result+ would have raised.
            #
            # @param run [Html2rss::Curation::Test::Result]
            # @param config [Hash{Symbol=>Object}]
            # @return [Html2rss::FeedResult]
            def served_feed(run, config)
              return run.feed_result if run.feed_result
              raise run.error if run.error

              # A schema failure carries no error object; core raises its own error before any fetch.
              Html2rss.feed_result(config)
            end

            # Signs the validated Customize claims (strategy, selectors, options) beside the URL.
            #
            # @param params [Html2rss::Web::Api::V1::FeedMetadata::CreateParams]
            # @param account [Hash]
            # @return [String]
            # @raise [Html2rss::Web::InternalServerError] when no token could be minted
            def mint_token(params, account)
              FeedToken.generate(account.fetch(:username), params.url, strategy: params.strategy,
                                                                       selectors: params.selectors,
                                                                       options: params.options) or
                raise InternalServerError, 'Failed to create feed'
            end

            # @param requested_name [String, nil]
            # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
            # @param url [String]
            # @return [String]
            def resolve_feed_name(requested_name, result, url)
              return requested_name unless requested_name.to_s.empty?

              site_title = result.payload&.site_title
              return site_title unless site_title.to_s.empty?

              Url.for_channel(url).channel_titleized
            end

            # @param feed_token [String]
            # @return [Html2rss::Web::Feeds::Contracts::ResolvedSource]
            def resolved_source_for(feed_token)
              Feeds::SourceResolver.call(
                Feeds::Contracts::Request.new(target_kind: :token, feed_name: nil, token: feed_token, params: {},
                                              purpose: 'create')
              )
            end

            # @param result [Html2rss::Web::Feeds::Contracts::RenderResult]
            # @return [void]
            def ensure_extractable!(result)
              return if result.status == :ok

              raise ErrorClassifier::DecidedError.new(result.decision, diagnostics: result.diagnostics,
                                                                       source_error_class: result.error_class,
                                                                       source_error_message: result.error_message)
            end

            # @param feed_data [Html2rss::Web::Api::V1::FeedMetadata::Metadata]
            # @return [Hash{Symbol=>Object}]
            def feed_attributes(feed_data)
              timestamp = Time.now.iso8601
              feed_data.to_h.merge(created_at: timestamp, updated_at: timestamp).slice(*FEED_ATTRIBUTE_KEYS)
            end

            # @param error [StandardError]
            # @param params [Html2rss::Web::Api::V1::FeedMetadata::CreateParams, nil]
            # @return [Hash{Symbol=>Object}]
            def create_failure_details(error, params)
              error_class, error_message = failure_origin(error)
              {
                error_class:,
                error_message:,
                error_code: ErrorClassifier.classify(error).code,
                **ErrorClassifier::Diagnostics.from_error(error).to_h
              }.tap { |details| details[:url] = params.url if params }
            end

            # Names the failure a {ErrorClassifier::DecidedError} was decided for, so the log shows the real cause.
            #
            # @param error [StandardError]
            # @return [Array(String, String)] error class and message
            def failure_origin(error)
              if error.is_a?(ErrorClassifier::DecidedError) && error.source_error_class
                return [error.source_error_class, error.source_error_message]
              end

              [error.class.name, error.message]
            end

            # @param status [Symbol]
            # @param details [Hash{Symbol=>Object}]
            # @return [void]
            def emit_create(status:, details:)
              level = status == :success ? :info : :warn
              Observability.emit(event_name: 'feed.create', outcome: status.to_s, details:, level:)
            end
          end
        end
      end
    end
  end
end
