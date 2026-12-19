# frozen_string_literal: true

module Html2rss
  module Web
    ##
    # HTTP 422 error for a validly signed feed token whose signed claims can no longer be served as written.
    class FeedRecreateRequiredError < HttpError
      DEFAULT_MESSAGE = 'This feed was created before a parser update and can no longer be served. ' \
                        'Recreate this feed to get a working link.'
      STATUS = 422
      CODE = 'FEED_RECREATE_REQUIRED'
    end
  end
end
