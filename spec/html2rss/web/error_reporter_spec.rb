# frozen_string_literal: true

require 'spec_helper'
require 'rack'
require 'stringio'

RSpec.describe Html2rss::Web::ErrorReporter do
  let(:errors_io) { StringIO.new }
  let(:env) { { 'rack.errors' => errors_io } }
  let(:request) { Rack::Request.new(env) }
  let(:error) { RuntimeError.new('boom') }
  let(:internal) { Html2rss::Web::ErrorClassifier::Decisions::INTERNAL_SERVER_ERROR }

  before do
    allow(Html2rss::Web::Observability).to receive(:emit)
    allow(Html2rss::Web::RuntimeEnv).to receive(:sentry_enabled?).and_return(true)
    stub_const('Sentry', Module.new { def self.capture_exception(_error) = nil })
    allow(Sentry).to receive(:capture_exception)
  end

  describe '.report' do
    it 'runs the event, rack log and sentry side effects once each', :aggregate_failures do
      described_class.report(request:, error:, decision: internal)

      expect(Html2rss::Web::Observability).to have_received(:emit).once
      expect(errors_io.string).to eq("boom\n")
      expect(Sentry).to have_received(:capture_exception).with(error).once
    end
  end

  describe '.emit_event' do
    it 'emits request.error with the classified details', :aggregate_failures do
      allow(Html2rss::Web::ErrorClassifier::Diagnostics).to receive(:from_error)
        .with(error).and_return(Html2rss::Web::ErrorClassifier::Diagnostics.new(strategy_used: 'faraday'))

      described_class.send(:emit_event, error, internal)

      expect(Html2rss::Web::Observability).to have_received(:emit).with(
        event_name: 'request.error', outcome: 'failure', level: :error,
        details: { error_class: 'RuntimeError', error_code: 'INTERNAL_SERVER_ERROR', error_message: 'boom', status: 500,
                   strategy_used: 'faraday' }
      )
    end

    it 'emits a client error below 500 at warn level' do
      error = Html2rss::Web::NotFoundError.new

      described_class.send(:emit_event, error, Html2rss::Web::ErrorClassifier.classify(error))

      expect(Html2rss::Web::Observability).to have_received(:emit)
        .with(hash_including(event_name: 'request.error', level: :warn))
    end
  end

  describe '.log_internal' do
    it 'writes the bare message without a request id' do
      described_class.send(:log_internal, request, error, internal)

      expect(errors_io.string).to eq("boom\n")
    end

    it 'writes nothing for an HTTP error even at 500 and above', :aggregate_failures do
      unhealthy = Html2rss::Web::HealthCheckFailedError.new('down')
      decision = Html2rss::Web::ErrorClassifier.classify(unhealthy)

      described_class.send(:log_internal, request, unhealthy, decision)

      expect(decision.server_error?).to be(true)
      expect(errors_io.string).to be_empty
    end

    it 'bounds the request id it writes' do
      env['HTTP_X_REQUEST_ID'] = 'r' * 5_000

      described_class.send(:log_internal, request, error, internal)

      expect(errors_io.string.length).to be < 500
    end

    it 'writes nothing for a decision below 500', :aggregate_failures do
      client = Html2rss::Web::ErrorClassifier.classify(Html2rss::Web::BadRequestError.new('bad input'))

      described_class.send(:log_internal, request, StandardError.new('client input'), client)

      expect(client.status).to be < 500
      expect(errors_io.string).to be_empty
    end

    it 'prefixes the id from the request context' do
      env['html2rss.request_context'] = Struct.new(:request_id).new('ctx-1')
      env['HTTP_X_REQUEST_ID'] = 'hdr-1'

      described_class.send(:log_internal, request, error, internal)

      expect(errors_io.string).to eq("[request_id=ctx-1] boom\n")
    end

    it 'falls back to the X-Request-Id header' do
      env['HTTP_X_REQUEST_ID'] = 'hdr-1'

      described_class.send(:log_internal, request, error, internal)

      expect(errors_io.string).to eq("[request_id=hdr-1] boom\n")
    end

    it 'falls back to the header when the context has no id' do
      env['html2rss.request_context'] = Struct.new(:request_id).new(nil)
      env['HTTP_X_REQUEST_ID'] = 'hdr-1'

      described_class.send(:log_internal, request, error, internal)

      expect(errors_io.string).to eq("[request_id=hdr-1] boom\n")
    end

    it 'skips HTTP errors' do
      not_found = Html2rss::Web::NotFoundError.new('nope')
      described_class.send(:log_internal, request, not_found, Html2rss::Web::ErrorClassifier.classify(not_found))

      expect(errors_io.string).to be_empty
    end
  end

  describe '.capture_unexpected' do
    it 'captures unexpected internal faults in Sentry' do
      described_class.send(:capture_unexpected, error, internal)

      expect(Sentry).to have_received(:capture_exception).with(error)
    end

    it 'skips HTTP errors' do
      described_class.send(:capture_unexpected, Html2rss::Web::NotFoundError.new('nope'), internal)

      expect(Sentry).not_to have_received(:capture_exception)
    end

    it 'skips non-internal decisions' do
      described_class.send(:capture_unexpected, error, Html2rss::Web::ErrorClassifier::Decisions::GATEWAY_TIMEOUT)

      expect(Sentry).not_to have_received(:capture_exception)
    end

    it 'skips when Sentry is disabled' do
      allow(Html2rss::Web::RuntimeEnv).to receive(:sentry_enabled?).and_return(false)

      described_class.send(:capture_unexpected, error, internal)

      expect(Sentry).not_to have_received(:capture_exception)
    end

    it 'never lets a Sentry failure break error handling' do
      allow(Sentry).to receive(:capture_exception).and_raise(IOError, 'sentry down')

      expect { described_class.send(:capture_unexpected, error, internal) }.not_to raise_error
    end
  end
end
