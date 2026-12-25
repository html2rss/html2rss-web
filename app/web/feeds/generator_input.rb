# frozen_string_literal: true

module Html2rss
  module Web
    module Feeds
      ##
      # Single owner of token-feed config expansion, so a preview can never diverge
      # from the feed a reader later receives.
      module GeneratorInput
        class << self
          ##
          # Builds the generator config for a signed token feed.
          #
          # Without +selectors+ the config keeps +auto_source+. With them, the signed
          # selectors replace it, so the gem does not also run the general scrapers.
          #
          # Signed +options+ merge in config-shaped: +filters+ on both paths, +channel+ language and time
          # zone beside the bound URL, and +auto_source+ (only ever present without selectors).
          #
          # @param url [String] channel URL bound to the token
          # @param strategy [String, nil] token strategy; nil or blank resolves to the default
          # @param selectors [Hash{Symbol=>Object}, nil] validated selectors, see {SelectorsDocument.parse}
          # @param options [Hash{Symbol=>Object}, nil] validated options, see {CustomizeOptionsDocument.parse}
          # @return [Hash{Symbol=>Object}]
          # @raise [Html2rss::Web::BadRequestError] when the strategy is unsupported
          def for_token(url:, strategy: nil, selectors: nil, options: nil)
            expanded = LocalConfig.global.slice(:stylesheets, :headers).merge(
              strategy: strategy_name(strategy).to_sym,
              **options,
              channel: { **options&.dig(:channel), url: }
            )
            selectors ? expanded.merge(selectors:) : expanded.merge(auto_source: expanded.fetch(:auto_source, {}))
          end

          # Labels the fetch purpose for Botasaurus request logs, applied where the scrape runs so the
          # generator input a token expands to stays purely token-derived. Core accepts
          # +request.botasaurus+ under every strategy and keeps +caller+ out of its response cache key.
          #
          # @param config [Hash{Symbol=>Object}]
          # @param caller [String] +'create'+ (a person is waiting) or +'refresh'+ (serving an existing feed)
          # @return [Hash{Symbol=>Object}]
          def with_caller(config, caller)
            botasaurus = { **config.dig(:request, :botasaurus), caller: }
            config.merge(request: { **config[:request], botasaurus: })
          end

          # The one gate for a client- or token-supplied strategy: blank means the gem default, anything
          # else must be registered with core's RequestService.
          #
          # @param strategy [String, nil]
          # @return [String]
          # @raise [Html2rss::Web::BadRequestError] when the strategy is unsupported
          def strategy_name(strategy)
            name = strategy.to_s.strip
            default = Config.default_strategy_name.to_s
            return default if name.empty? || name == default
            raise BadRequestError, 'Unsupported strategy' unless RequestService.strategy_registered?(name)

            name
          end
        end
      end
    end
  end
end
