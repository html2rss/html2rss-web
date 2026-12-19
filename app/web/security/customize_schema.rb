# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # Versioned shape of the Customize claims (selectors and options) signed into a feed token.
    #
    # The version is minted and signed with the claims. {.migrate} is the one seam that lifts an older
    # signed shape to the config shape the pinned html2rss gem accepts today; when a gem bump changes that
    # shape, bump {VERSION} and add the step here instead of editing signed tokens.
    #
    # Version history:
    # - 1: initial shape.
    # - 2: html2rss parses HTML with the HTML5 algorithm, which can change what selectors match. Version-1
    #   tokens carrying selectors are rejected ("recreate this feed"); version-1 options alone still apply.
    module CustomizeSchema
      # Version minted into new tokens that carry selectors or options.
      VERSION = 2

      class << self
        ##
        # @param version [Object] signed version; required whenever claims are present
        # @param selectors [Hash{Symbol=>Object}, nil] signed selectors as stored in the token
        # @param options [Hash{Symbol=>Object}, nil] signed options as stored in the token
        # @return [Hash{Symbol=>Object}] +selectors:+ and +options:+ in the current config shape
        # @raise [Html2rss::Web::BadRequestError] when claims carry a missing or unknown version
        # @raise [Html2rss::Web::FeedRecreateRequiredError] when a version-1 token carries selectors
        def migrate(version:, selectors:, options:)
          claims = { selectors:, options: }
          return claims unless selectors || options
          raise BadRequestError, 'Unsupported customize version' unless (1..VERSION).cover?(version)
          raise FeedRecreateRequiredError if version < VERSION && selectors

          claims
        end
      end
    end
  end
end
