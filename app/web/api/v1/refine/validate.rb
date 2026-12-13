# frozen_string_literal: true

module Html2rss
  module Web
    module Api
      module V1
        module Refine
          ##
          # Server-authoritative selectors check: the gem validation report plus exportable YAML.
          module Validate
            class << self
              # @param request [Rack::Request]
              # @return [Hash{Symbol=>Object}] API success payload
              def call(request)
                account = Access.ensure_allowed!(request)
                body = JsonBody.object(request)
                url = PageUrl.optional(body['url'], account)
                raw = body.fetch('selectors') { raise BadRequestError, 'selectors is required' }
                report, selectors = SelectorsDocument.assess(raw)

                Response.success(response: request.response,
                                 data: { report: report.to_h, selectors:, yaml: export_yaml(selectors, url) })
              end

              private

              # @param selectors [Hash, nil]
              # @param url [String, nil]
              # @return [String, nil]
              def export_yaml(selectors, url)
                return unless selectors

                Html2rss::Config.to_yaml(url ? { channel: { url: }, selectors: } : { selectors: })
              end
            end
          end
        end
      end
    end
  end
end
