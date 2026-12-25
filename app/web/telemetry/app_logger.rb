# frozen_string_literal: true

require 'json'
require 'logger'
require 'time'
module Html2rss
  module Web
    module AppLogger
      class << self
        # rubocop:disable ThreadSafety/ClassInstanceVariable
        # @return [Logger]
        def logger
          @logger ||= build_logger
        end

        # @return [void]
        def reset_logger!
          @logger = @output = nil
        end

        # Sends log lines to +io+ instead of stdout (the CLI keeps stdout for its own output).
        #
        # @param io [IO]
        # @return [void]
        def log_to(io)
          @output = io
          @logger = nil
        end
        # rubocop:enable ThreadSafety/ClassInstanceVariable

        # Formatter for the html2rss gem logger: JSON line with request_id.
        # Structured gem payloads (JSON with +event_name+) keep columnar fields;
        # free-form strings stay under +message+.
        #
        # @return [Proc]
        def gem_formatter
          lambda do |severity, datetime, _progname, msg|
            format_entry(severity, datetime, nil, gem_message_payload(msg))
          end
        end

        private

        # @param msg [Object]
        # @return [Hash{Symbol=>Object}]
        def gem_message_payload(msg)
          RequestContext.current_h.merge(component: 'html2rss').merge(gem_body(msg))
        end

        # @param msg [Object]
        # @return [Hash{Symbol=>Object}]
        def gem_body(msg)
          structured = gem_structured_payload(msg)
          return sanitize_gem_structured(structured) if structured

          { message: LogSanitizer.sanitize_text(msg, limit: LogSanitizer::MESSAGE_LIMIT) }
        end

        # @param msg [Object]
        # @return [Hash{Symbol=>Object}, nil]
        def gem_structured_payload(msg)
          candidate = msg.is_a?(Hash) ? msg.transform_keys(&:to_sym) : parsed_json(msg.to_s)
          candidate if candidate&.key?(:event_name)
        end

        # @param structured [Hash{Symbol=>Object}]
        # @return [Hash{Symbol=>Object}]
        def sanitize_gem_structured(structured)
          details = LogSanitizer.sanitize_details(structured)
          case details
          in { message: String => text } then details.merge(message: LogSanitizer.sanitize_text(text, limit: LogSanitizer::MESSAGE_LIMIT))
          else details
          end
        end

        # @return [Logger]
        def build_logger
          # Falcon workers inherit a block-buffered $stdout when attached to a Docker
          # pipe; sync forces each JSON line to flush immediately for OpenObserve.
          output = @output || $stdout # rubocop:disable ThreadSafety/ClassInstanceVariable
          output.sync = true
          Logger.new(output).tap do |log|
            log.formatter = method(:format_entry)
          end
        end

        # @param severity [String]
        # @param datetime [Time]
        # @param _progname [String, nil]
        # @param message [String]
        # @return [String]
        def format_entry(severity, datetime, _progname, message)
          payload = base_payload(severity, datetime).merge(normalize_message(message))
          "#{payload.to_json}\n"
        end

        # @param severity [String]
        # @param datetime [Time]
        # @return [Hash{Symbol=>Object}]
        def base_payload(severity, datetime)
          {
            timestamp: datetime.iso8601,
            level: severity,
            service: 'html2rss-web'
          }
        end

        # @param message [Object]
        # @return [Hash{Symbol=>Object}]
        def normalize_message(message)
          return message if message.is_a?(Hash)

          text = message.to_s
          parsed_json(text) || { message: text }
        end

        # Parses a JSON object line; plain text, arrays and malformed JSON yield +nil+.
        #
        # @param message [String]
        # @return [Hash{Symbol=>Object}, nil]
        def parsed_json(message)
          # Cheap guard: plain-text log lines must not pay for a raised ParserError.
          return unless message.lstrip.start_with?('{')

          JSON.parse(message, symbolize_names: true)
        rescue JSON::ParserError
          nil
        end
      end
    end
  end
end
