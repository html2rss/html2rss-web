# frozen_string_literal: true

if ENV['OPENAPI']
  require 'rspec/openapi'

  RSpec::OpenAPI.path = 'public/openapi.yaml'
  RSpec::OpenAPI.title = 'html2rss-web API'
  RSpec::OpenAPI.application_version = Html2rss::Web::VERSION
  # 3.1 aligns with JSON Schema 2020-12; nullables become `type: [..., null]` unions.
  RSpec::OpenAPI.openapi_version = '3.1.0'
  RSpec::OpenAPI.enable_example = false
  RSpec::OpenAPI.enable_example_summary = false
  RSpec::OpenAPI.example_types = [:request]
  RSpec::OpenAPI.request_headers = %w[Authorization If-None-Match]
  # Relative to the document (OpenAPI 3.1), so each instance's /openapi.yaml points at its own API.
  RSpec::OpenAPI.servers = [{ url: '/api/v1', description: 'This instance' }]
  RSpec::OpenAPI.info = {
    description: 'RESTful API for converting websites to RSS feeds.',
    contact: {
      name: 'html2rss-web Support',
      url: 'https://github.com/html2rss/html2rss-web'
    },
    license: {
      name: 'MIT',
      url: 'https://opensource.org/licenses/MIT'
    }
  }
  RSpec::OpenAPI.security_schemes = {
    'BearerAuth' => {
      description: 'Bearer token authentication for API access.',
      type: 'http',
      scheme: 'bearer',
      bearerFormat: 'JWT'
    }
  }

  RSpec::OpenAPI.summary_builder = lambda { |example|
    example.metadata.dig(:example_group, :openapi, :summary) || example.metadata[:summary]
  }
  RSpec::OpenAPI.tags_builder = lambda { |example|
    example.metadata.dig(:example_group, :openapi, :tags) || example.metadata[:tags]
  }
  RSpec::OpenAPI.description_builder = lambda { |example|
    # +openapi_description+ gives examples sharing a status one wording (RSpec reserves +description+).
    example.metadata[:openapi_description] || example.metadata.dig(:example_group, :openapi, :description) ||
      example.metadata[:description] || example.description
  }

  # Keep path keys relative to /api/v1 because servers include the versioned base path.
  RSpec::OpenAPI.post_process_hook = lambda do |_path, _records, spec|
    token_feed_error_statuses = %w[401 403 429 500 503 504].freeze
    token_feed_empty_statuses = %w[422].freeze
    feed_headers = {
      'ETag' => {
        'description' => 'Strong validator of the feed bytes; send it back in If-None-Match to get a 304.',
        'schema' => { 'type' => 'string' }
      },
      'X-Html2rss-Stale' => {
        'description' => 'Present (true) when the refetch failed with a server error and this is the last ' \
                         'good copy, served for at most one feed TTL after it expired.',
        'schema' => { 'type' => 'string', 'enum' => ['true'] }
      }
    }.freeze
    feed_header_statuses = %w[200 304].freeze
    rate_limit_scope = 'Sent when rate limiting is enabled, except on responses a shared cache may store; ' \
                       'counted per worker process (draft-ietf-httpapi-ratelimit-headers-06).'
    rate_limit_headers = {
      'RateLimit-Limit' => 'Requests a client may make per window.',
      'RateLimit-Remaining' => 'Requests left in the current window; a live fetch costs more than one.',
      'RateLimit-Reset' => 'Seconds until the next request is admitted, or until the oldest request ' \
                           'leaves the window while requests remain.'
    }.transform_values do |description|
      { 'description' => "#{description} #{rate_limit_scope}", 'schema' => { 'type' => 'integer' } }
    end.freeze

    stringify = lambda do |value|
      case value
      when Hash
        value.each_with_object({}) { |(key, nested_value), mapped| mapped[key.to_s] = stringify.call(nested_value) }
      when Array
        value.map { |item| stringify.call(item) }
      else
        value
      end
    end

    deep_sort = lambda do |value|
      case value
      when Hash
        value.keys.sort_by(&:to_s).to_h { |key| [key, deep_sort.call(value[key])] }
      when Array
        value.map { |item| deep_sort.call(item) }
      else
        value
      end
    end

    merge_responses = lambda do |existing_responses, new_responses|
      canonical_description = lambda do |*responses|
        descriptions = responses
                       .filter_map { |response| response['description']&.to_s&.strip }
                       .reject(&:empty?)
                       .uniq

        next nil if descriptions.empty?

        # Prefer the most generic/canonical wording when duplicate examples define
        # the same status differently.
        descriptions.min_by { |description| [description.length, description] }
      end

      statuses = existing_responses.keys | new_responses.keys

      statuses.each_with_object({}) do |status, merged_responses|
        current = existing_responses[status] || {}
        incoming = new_responses[status] || {}
        merged_response = current.merge(incoming)

        current_content = current['content'] || {}
        incoming_content = incoming['content'] || {}
        if current_content.any? || incoming_content.any?
          content_types = current_content.keys | incoming_content.keys
          merged_response['content'] = content_types.to_h do |content_type|
            current_entry = current_content[content_type] || {}
            incoming_entry = incoming_content[content_type] || {}
            [content_type, current_entry.merge(incoming_entry)]
          end
        end

        current_headers = current['headers'] || {}
        incoming_headers = incoming['headers'] || {}
        if current_headers.any? || incoming_headers.any?
          merged_response['headers'] = current_headers.merge(incoming_headers)
        end

        merged_response['description'] = canonical_description.call(current, incoming)
        merged_responses[status] = merged_response
      end
    end

    token_feed_error_examples = {
      'text/plain' => {
        'example' => 'Failed to generate feed: Invalid token'
      }
    }

    token_feed_empty_examples = {
      'text/plain' => {
        'example' => Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.message
      }
    }

    token_feed_error_content = {
      'text/plain' => {
        'schema' => { 'type' => 'string' }
      }.merge(token_feed_error_examples.fetch('text/plain'))
    }.freeze
    token_feed_empty_content = {
      'text/plain' => {
        'schema' => { 'type' => 'string' }
      }.merge(token_feed_empty_examples.fetch('text/plain'))
    }.freeze

    string = { 'type' => 'string' }
    nullable = ->(schema) { { 'anyOf' => [schema, { 'type' => 'null' }] } }
    object = lambda do |properties, required: properties.keys|
      { 'type' => 'object', 'properties' => properties, 'required' => required.map(&:to_s) }
    end
    list = ->(item) { { 'type' => 'array', 'items' => item } }
    envelope = ->(data) { object.call({ 'success' => { 'type' => 'boolean' }, 'data' => data }) }
    selector_entry = object.call({ 'selector' => string, 'sample' => string, 'enhance' => { 'type' => 'boolean' } },
                                 required: %w[selector])
    issue = object.call({ 'path' => list.call(string), 'code' => string, 'message' => string,
                          'expected' => {}, 'actual' => {} }, required: %w[path code message])
    selectors_ref = { 'type' => 'object', 'additionalProperties' => true,
                      'description' => 'Selectors document, validated against the html2rss config schema.' }
    # Top-level customize options shared by feed creation and preview, see CustomizeOptionsDocument.
    customize_option_properties = {
      'filters' => {
        'type' => 'object', 'additionalProperties' => false,
        'description' => 'Optional customize item filters.',
        'properties' => {
          'exclude' => {
            'type' => 'array',
            'items' => {
              'type' => 'object', 'additionalProperties' => false, 'required' => %w[field contains],
              'properties' => { 'field' => { 'type' => 'string', 'enum' => %w[title url] },
                                'contains' => { 'type' => 'string', 'minLength' => 1 } }
            }
          }
        }
      },
      'auto_source' => {
        'type' => 'object', 'additionalProperties' => false,
        'description' => 'Optional customize auto-source options; rejected together with selectors.',
        'properties' => {
          'cleanup' => { 'type' => 'object', 'additionalProperties' => false,
                         'properties' => { 'keep_sponsored' => { 'type' => 'boolean' } } }
        }
      },
      'channel' => {
        'type' => 'object', 'additionalProperties' => false,
        'description' => 'Optional customize channel options; the channel URL stays bound to url.',
        'properties' => { 'language' => nullable.call(string),
                          'time_zone' => nullable.call(string).merge('description' => 'IANA time zone.') }
      }
    }.freeze
    strategy_property = { 'type' => 'string',
                          'description' => 'Optional strategy GET /strategies lists; ignored with Customize off.' }
    preview_strategy = { 'type' => 'string',
                         'description' => 'Optional strategy GET /strategies lists; blank uses the gem default.' }
    sample_item = object.call({ 'title' => string, 'url' => nullable.call(string),
                                'published_at' => nullable.call({ 'type' => 'string', 'format' => 'date-time' }) })
    integer = { 'type' => 'integer' }
    metrics = {
      'type' => 'object', 'additionalProperties' => true,
      'properties' => {
        'item_count' => integer,
        'excluded_items' => integer.merge('description' => 'Items the signed filters dropped; present only when > 0.'),
        'enhance_gains' => object.call({ 'items_probed' => integer,
                                         'keys_added' => { 'type' => 'object', 'additionalProperties' => integer },
                                         'descriptions_added' => integer, 'no_op' => { 'type' => 'boolean' } })
      }
    }
    outline_entry = object.call({ 'selector' => string, 'count' => integer, 'sample' => string, 'href' => string },
                                required: %w[selector count sample])
    dom_outline = list.call(outline_entry).merge(
      'description' => 'Repeated containers of the page, from core; empty unless no items were extracted.'
    )
    failure = object.call({ 'kind' => string, 'code' => string, 'message' => string }).merge(
      'description' => 'Why a run that reached the page extracted nothing: core kind, classified code, message.'
    )
    suggestion = object.call({ 'patch' => { 'type' => 'object', 'additionalProperties' => true,
                                            'description' => 'Config fragment to deep-merge into the options.' },
                               'summary' => string })
    quality_report = object.call({ 'warnings' => list.call(string),
                                   'metrics' => metrics,
                                   'native_feed' => { 'type' => 'string', 'format' => 'uri',
                                                      'description' => 'The page\'s own feed, when core found one.' },
                                   'defer_reason' => string.merge('description' => 'Why to prefer native_feed.'),
                                   'suggestions' => {
                                     'type' => 'object', 'additionalProperties' => list.call(suggestion),
                                     'description' => 'Fixes by warning code, from core; absent when none applies.'
                                   } },
                                 required: %w[warnings metrics])
    preview_properties = {
      'item_count' => { 'type' => 'integer', 'description' => 'Full number of extracted items.' },
      'sample_items' => list.call(sample_item).merge(
        'maxItems' => 100, 'description' => 'Extracted items, truncated at 100; item_count is the full count.'
      ),
      'quality_report' => nullable.call(quality_report),
      'failure_kind' => nullable.call({ 'enum' => %w[schema execution min_items quality] }),
      'validation_issues' => nullable.call(list.call(issue)),
      'failure' => nullable.call(failure),
      'dom_outline' => dom_outline
    }.freeze
    # What create already extracted: the feed's own items and, when this request ran the scrape, whether core's
    # quality report rates it poor; plus the fields above while Customize is on. Absent fields mean the page needs
    # its own preview request.
    created_item = object.call({ 'title' => string, 'url' => nullable.call(string),
                                 'published_at' => nullable.call({ 'type' => 'string', 'format' => 'date-time' }),
                                 'excerpt' => nullable.call(string) })
    created_preview = object.call(
      preview_properties.merge(
        'sample_items' => list.call(created_item).merge(
          'maxItems' => 100, 'description' => 'The feed\'s first 100 items; item_count is the full count.'
        ),
        'looks_poor' => { 'type' => 'boolean',
                          'description' => 'Whether core rates the feed poor; absent when core does not rate it.' }
      ),
      required: %w[item_count sample_items]
    ).merge('description' => 'The extraction create ran, so the result page makes no request of its own.')
    candidate_buckets = %w[items title link published].to_h { |bucket| [bucket, list.call(selector_entry)] }
    customize_contracts = {
      '/feeds/validate' => {
        request: object.call({ 'url' => string, 'selectors' => selectors_ref }, required: %w[selectors]),
        data: object.call({
                            'report' => object.call({ 'success' => { 'type' => 'boolean' },
                                                      'issues' => list.call(issue) }),
                            'selectors' => nullable.call(selectors_ref),
                            'yaml' => nullable.call(string)
                          })
      },
      '/feeds/preview' => {
        request: object.call({ 'url' => string, 'selectors' => selectors_ref, 'strategy' => preview_strategy,
                               **customize_option_properties }, required: %w[url]),
        data: object.call(preview_properties)
      },
      '/feeds/suggestions' => {
        request: object.call({ 'url' => string, 'items_selector' => string }, required: %w[url]),
        data: object.call({
                            'candidates' => object.call(candidate_buckets),
                            'strategy' => nullable.call(string),
                            'segment_strategy' => nullable.call(string),
                            'admission_drops' => { 'type' => 'object',
                                                   'additionalProperties' => { 'type' => 'integer' } },
                            'dom_outline' => list.call(outline_entry).merge(
                              'description' => 'Repeated containers of the page, from core; empty unless core ' \
                                               'found no items selector candidate.'
                            )
                          })
      }
    }.freeze

    path_map = spec['paths'] || spec[:paths]
    next unless path_map.is_a?(Hash)

    normalized_paths = {}
    path_map.each do |raw_path, operation|
      original_path = raw_path.to_s
      # Customize actions share the /feeds/<segment> shape with render-by-token; the route table tells them apart.
      normalized = if original_path.match?(%r{\A/api/v1/feeds/[^/]+\z}) &&
                      !Html2rss::Web::Routes::ApiV1::FeedRoutes.customize_path?(original_path)
                     '/feeds/{token}'
                   elsif original_path.start_with?('/api/v1')
                     original_path.delete_prefix('/api/v1')
                   else
                     original_path
                   end
      normalized = '/' if normalized.empty?
      normalized_paths[normalized] ||= {}

      stringify.call(operation).each do |verb, operation_doc|
        existing = normalized_paths[normalized][verb]

        if existing
          merged = existing.merge(operation_doc)
          merged['responses'] = merge_responses.call(existing['responses'] || {}, operation_doc['responses'] || {})
          merged['parameters'] = [*(existing['parameters'] || []), *(operation_doc['parameters'] || [])]
          merged['parameters'].uniq! { |parameter| [parameter['name'], parameter['in']] }
          normalized_paths[normalized][verb] = deep_sort.call(merged)
        else
          normalized_paths[normalized][verb] = deep_sort.call(operation_doc)
        end

        normalized_paths[normalized][verb]['description'] ||= normalized_paths[normalized][verb]['summary']

        if normalized == '/feeds' && verb == 'post'
          # Recorded examples would overfit selectors to one sample; the server validates the shape.
          body_schema = normalized_paths[normalized][verb].dig('requestBody', 'content', 'application/json', 'schema')
          body_properties = body_schema&.dig('properties')
          body_properties&.store(
            'selectors',
            { 'type' => 'object', 'additionalProperties' => true,
              'description' => 'Optional customize selectors, validated against the html2rss config schema.' }
          )
          body_properties&.merge!(customize_option_properties, 'strategy' => strategy_property)
          normalized_paths[normalized][verb]
            .dig('responses', '201', 'content', 'application/json', 'schema', 'properties', 'data', 'properties')
            &.store('preview', created_preview)
        end

        if normalized == '/configs' && verb == 'get'
          # Parameter names come from the config set; inferring them would churn the contract on every configs bump.
          normalized_paths[normalized][verb]
            .dig('responses', '200', 'content', 'application/json', 'schema', 'properties', 'data', 'properties',
                 'configs', 'items', 'properties', 'parameters', 'properties')
            &.merge!(
              'defaults' => { 'type' => 'object',
                              'description' => 'Default value per parameter name.',
                              'additionalProperties' => true },
              'schema' => { 'type' => 'object', 'additionalProperties' => true,
                            'description' => 'Parameter definition per parameter name, from the config.' }
            )
        end

        if normalized == '/' && verb == 'get'
          # The token is optional here (security allows anonymous), so the recorded header is not a required parameter.
          normalized_paths[normalized][verb]['parameters']&.reject! do |parameter|
            parameter['in'] == 'header' && parameter['name'] == 'Authorization'
          end
          if normalized_paths[normalized][verb]['parameters'] == []
            normalized_paths[normalized][verb].delete('parameters')
          end
          # Merging the recorded examples drops the fields only some of them have; both are optional.
          instance = normalized_paths[normalized][verb]
                     .dig('responses', '200', 'content', 'application/json', 'schema', 'properties', 'data',
                          'properties', 'instance', 'properties')
          instance&.store('customize', object.call({ 'enabled' => { 'type' => 'boolean' } }).merge(
                                         'description' => 'Customize capability, present only for an authenticated ' \
                                                          'caller or with a demo_token.'
                                       ))
          instance&.dig('feed_creation', 'properties')&.store(
            'demo_token', string.merge('description' => 'The public placeholder token, present only while a ' \
                                                        'development instance accepts it.')
          )
        end

        # Recorded examples overfit these to one sample (null failure kinds, single-key selectors).
        if (contract = customize_contracts[normalized])
          operation = normalized_paths[normalized][verb]
          operation.dig('requestBody', 'content', 'application/json')&.store('schema', contract.fetch(:request))
          operation.dig('responses', '200', 'content', 'application/json')&.store(
            'schema', envelope.call(contract.fetch(:data))
          )
        end

        if normalized.start_with?('/feeds/{token}')
          normalized_paths[normalized][verb]['parameters'] ||= []
          has_token_param = normalized_paths[normalized][verb]['parameters'].any? do |parameter|
            parameter['name'] == 'token' && parameter['in'] == 'path'
          end
          unless has_token_param
            normalized_paths[normalized][verb]['parameters'] << {
              'name' => 'token',
              'in' => 'path',
              'required' => true,
              'schema' => { 'type' => 'string' }
            }
          end
        end

        # Inject Retry-After header for rate limiting and timeout responses
        %w[429 503 504].each do |status| # rubocop:disable Performance/CollectionLiteralInLoop
          response = normalized_paths[normalized][verb].dig('responses', status)
          next unless response

          response['headers'] ||= {}
          response['headers']['Retry-After'] = {
            'description' => 'The number of seconds to wait before retrying the request.',
            'schema' => { 'type' => 'integer' }
          }
        end

        # The limiter governs every path but its exemptions, on every status it answers.
        unless Html2rss::Web::RequestTarget::RATE_LIMIT_EXEMPT.match?(original_path)
          normalized_paths[normalized][verb]['responses']&.each_value do |response|
            response['headers'] = (response['headers'] || {}).merge(rate_limit_headers)
          end
        end

        next unless normalized == '/feeds/{token}'

        # Only the conditional GET example sends it, so rspec-openapi wrongly records it as required.
        normalized_paths[normalized][verb]['parameters'].each do |parameter|
          parameter['required'] = false if parameter['name'] == 'If-None-Match'
        end

        feed_header_statuses.each do |status|
          response = normalized_paths[normalized][verb].dig('responses', status)
          next unless response

          response['headers'] = (response['headers'] || {}).merge(feed_headers)
        end

        token_feed_error_statuses.each do |status|
          response = normalized_paths[normalized][verb].dig('responses', status)
          next unless response

          response['content'] = token_feed_error_content
        end

        token_feed_empty_statuses.each do |status|
          response = normalized_paths[normalized][verb].dig('responses', status)
          next unless response

          response['content'] = token_feed_empty_content
        end
      end
    end

    if spec.key?('paths')
      spec['paths'] = deep_sort.call(normalized_paths)
    else
      spec[:paths] = deep_sort.call(normalized_paths)
    end

    tags = [
      { 'name' => 'Root', 'description' => 'API metadata and service-level information.' },
      { 'name' => 'Catalog', 'description' => 'Public feed-directory catalog metadata.' },
      { 'name' => 'Health', 'description' => 'Health and readiness endpoints.' },
      { 'name' => 'Strategies', 'description' => 'Feed extraction strategy discovery.' },
      { 'name' => 'Feeds',
        'description' => 'Feed creation, rendering, and Customize validate, preview and suggestions.' }
    ]

    if spec.key?('tags')
      spec['tags'] = tags
    else
      spec[:tags] = tags
    end
  end
end
