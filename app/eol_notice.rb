# frozen_string_literal: true

require 'rss'

module Html2rss
  module Web
    ##
    # Owns the end-of-life notice of this legacy image: the successor image,
    # the migration guide, the boot warning and the monthly feed item.
    module EolNotice
      SUCCESSOR_IMAGE = 'html2rss/web'
      GUIDE_URL = 'https://html2rss.github.io/web-application/guides/migrate-from-gilcreator-image/'
      TITLE = "html2rss-web: this image is no longer updated, move to #{SUCCESSOR_IMAGE}".freeze
      MESSAGE = 'The gilcreator/html2rss-web image has reached its end of life and gets no more updates. ' \
                "Move to the #{SUCCESSOR_IMAGE} image by following the migration guide: #{GUIDE_URL}".freeze

      module_function

      ##
      # Prepends this month's notice item to the feed, once.
      # @param feed [RSS::Rss]
      # @param now [Time]
      # @return [RSS::Rss] the given feed
      def add_to(feed, now: Time.now)
        month = now.getutc
        guid = format('html2rss-web-eol-%<year>04d-%<month>02d', year: month.year, month: month.month)
        items = feed.channel.items
        items.unshift(build_item(guid, Time.utc(month.year, month.month, 1))) if items.none? do |item|
          item.guid&.content == guid
        end
        feed
      end

      ##
      # Prints the end-of-life warning to stderr (not Kernel#warn, which a nil $VERBOSE silences).
      def warn_at_boot
        $stderr.write("[html2rss-web] END OF LIFE: #{MESSAGE}\n")
      end

      def build_item(guid, pub_date)
        RSS::Rss::Channel::Item.new.tap do |item|
          item.title = TITLE
          item.link = GUIDE_URL
          item.description = MESSAGE
          item.guid = RSS::Rss::Channel::Item::Guid.new(false, guid)
          item.pubDate = pub_date
        end
      end
      private_class_method :build_item
    end
  end
end
