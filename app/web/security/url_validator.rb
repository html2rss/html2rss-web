# frozen_string_literal: true

require 'html2rss/url'

module Html2rss
  module Web
    ##
    # URL validation and pattern matching utilities built on Html2rss::Url
    module UrlValidator
      MAX_URL_LENGTH = 2048
      DEFAULT_PORTS = { 'http' => 80, 'https' => 443 }.freeze
      HOST_TOKENS = { '*' => '[^.]*', '*.' => '(?:[^.]+\.)+' }.freeze
      PATTERN = %r{\A(?<scheme>[a-z][a-z0-9+.-]*)://(?<host>[^/?#:]*)(?::(?<port>\d+))?(?<target>[^#]*)\z}i

      class << self
        # @param url [String]
        # @return [String, nil]
        def canonical_url(url)
          normalize_url(url)
        end

        # @param url [String]
        # @return [Boolean]
        def valid_url?(url)
          !canonical_url(url).nil?
        end

        # @param account [Hash]
        # @param url [String]
        # @return [Boolean]
        def url_allowed?(account, url)
          return false unless account
          return false unless (normalized_url = canonical_url(url))

          Array(account[:allowed_urls]).any? do |pattern|
            wildcard?(pattern) ? match_wildcard?(pattern, normalized_url) : match_exact?(pattern, normalized_url)
          end
        end

        private

        def match_exact?(pattern, normalized_url)
          canonical_url(pattern) == normalized_url
        end

        # Matches per component so `*` in the host cannot reach into path, query or fragment.
        # mutant:disable - `Url` resolves to the same constant lexically; the mutation is equivalent.
        def match_wildcard?(pattern, normalized_url)
          return true if pattern == '*'
          return false unless (parts = PATTERN.match(pattern))

          url = Html2rss::Url.from_absolute(normalized_url)
          parts[:scheme].casecmp?(url.scheme) && port_for(parts) == url.port &&
            host_regexp(parts[:host]).match?(url.host) && match_target?(parts[:target], url)
        end

        # Html2rss::Url reports nil for the scheme's default port; map the pattern the same way.
        def port_for(parts)
          port = parts[:port]&.to_i
          port == DEFAULT_PORTS[parts[:scheme].downcase] ? nil : port
        end

        # A bare `*` matches any host; elsewhere `*` stays within one label and a leading `*.`
        # spans one or more subdomain labels.
        def host_regexp(host)
          source = host.gsub(/\A\*\.|\*|[^*]+/) { |token| HOST_TOKENS.fetch(token) { Regexp.escape(token) } }
          Regexp.new("\\A#{host == '*' ? '.+' : source}\\z", Regexp::IGNORECASE)
        end

        def match_target?(target, url)
          candidate = url.query ? "#{url.path}?#{url.query}" : url.path
          File.fnmatch?(target.empty? ? '*' : target, candidate, File::FNM_CASEFOLD)
        end

        def wildcard?(pattern)
          pattern.include?('*')
        end

        # mutant:disable - `Url` resolves to the same constant lexically; the mutation is equivalent.
        def normalize_url(url)
          return nil unless url.is_a?(String) && !url.empty? && url.length <= MAX_URL_LENGTH

          Html2rss::Url.for_channel(url).to_s
        rescue StandardError
          nil
        end
      end
    end
  end
end
