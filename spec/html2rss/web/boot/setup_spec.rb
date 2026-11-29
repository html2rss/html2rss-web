# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe Html2rss::Web::Boot::Setup do
  let(:boot_secret_key) { 'secret-key-123456789012345678901234' }
  let(:sentry_dsn) { 'https://example@sentry.invalid/1' }
  let(:boot_env) do
    {
      'RACK_ENV' => 'development',
      'HTML2RSS_SECRET_KEY' => boot_secret_key,
      'BUILD_TAG' => '2026-03-27',
      'GIT_SHA' => 'abc1234'
    }
  end

  before do
    allow(Html2rss::Web::Flags).to receive(:validate!)
    allow(Html2rss::Web::Boot::Sentry).to receive(:configure!)
    allow(Html2rss::Web::Registry::Sync).to receive(:boot!)
  end

  describe '.call!' do
    it 'validates environment state', :aggregate_failures do
      allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_environment!)
      allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_production_security!)

      described_class.call!

      expect(Html2rss::Web::EnvironmentValidator).to have_received(:validate_environment!).once
      expect(Html2rss::Web::EnvironmentValidator).to have_received(:validate_production_security!).once
      expect(Html2rss::Web::Flags).to have_received(:validate!).once
      expect(Html2rss::Web::Registry::Sync).to have_received(:boot!).once
    end

    it 'captures and scrubs sensitive env vars after validation', :aggregate_failures do
      expect_sensitive_env_during_validation

      ClimateControl.modify(scrubbed_env) do
        described_class.call!

        expect_runtime_env_to_match_boot_values
        expect_sensitive_env_to_be_scrubbed
      end
    end

    it 'configures Sentry for error reporting when a DSN is present', :aggregate_failures do
      stub_environment_validation
      allow(Html2rss::Web::Boot::Sentry).to receive(:configure!).and_call_original
      allow(Html2rss::Web::Boot::Sentry).to receive(:require).with('sentry-ruby').and_return(true)
      allow(Bundler).to receive(:require)
      fake_sentry = build_fake_sentry
      stub_const('Sentry', fake_sentry)

      ClimateControl.modify(boot_env.merge('SENTRY_DSN' => sentry_dsn)) do
        described_class.call!
      end

      expect_sentry_to_be_configured
    end

    it 'logs build metadata on startup' do
      stub_environment_validation
      logger = instance_double(Logger, info: nil)
      allow(Html2rss::Web::AppLogger).to receive(:logger).and_return(logger)

      ClimateControl.modify(boot_env) do
        described_class.call!
      end

      expect(logger).to have_received(:info).with(
        a_string_including('"build_tag":"2026-03-27"', '"git_sha":"abc1234"', '"event_name":"app.start"')
      )
    end
  end

  describe 'documentation URL' do
    let(:logger) { instance_double(Logger, info: nil, error: nil) }

    before { allow(Html2rss::Web::AppLogger).to receive(:logger).and_return(logger) }

    it 'logs the docs URL once at info level after the startup line', :aggregate_failures do
      stub_environment_validation

      ClimateControl.modify(boot_env) { described_class.call! }

      expect(logger).to have_received(:info).with(a_string_including('"event_name":"app.start"')).ordered
      expect(logger).to have_received(:info)
        .with(a_string_including(
                '"message":"html2rss-web is ready. Documentation and setup help: https://html2rss.github.io"',
                '"event_name":"app.docs"', '"docs_url":"https://html2rss.github.io"'
              )).once.ordered
    end

    it 'logs the troubleshooting URL and re-raises the original error', :aggregate_failures do
      failure = Class.new(StandardError)
      allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_environment!).and_raise(failure, 'bad env')

      ClimateControl.modify(boot_env) { expect { described_class.call! }.to raise_error(failure, 'bad env') }

      expect(logger).to have_received(:error).with(
        a_string_including(
          '"message":"html2rss-web failed to start (',
          '"event_name":"app.boot_failed"',
          '"docs_url":"https://html2rss.github.io/troubleshooting/troubleshooting/"'
        )
      ).once
      expect(logger).not_to have_received(:info).with(a_string_including('app.docs'))
    end
  end

  describe 'documentation URL when logging the success line fails' do
    it 'does not report a boot failure', :aggregate_failures do
      logger = instance_double(Logger, error: nil)
      allow(logger).to receive(:info) { |line| raise IOError, 'closed' if line.include?('app.docs') }
      allow(Html2rss::Web::AppLogger).to receive(:logger).and_return(logger)
      stub_environment_validation

      ClimateControl.modify(boot_env) { expect { described_class.call! }.to raise_error(IOError) }
      expect(logger).not_to have_received(:error)
    end
  end

  describe 'documentation URL when a validator exits' do
    it 'logs the troubleshooting URL and keeps the exit', :aggregate_failures do
      logger = instance_double(Logger, info: nil, error: nil)
      allow(Html2rss::Web::AppLogger).to receive(:logger).and_return(logger)
      allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_environment!).and_raise(SystemExit.new(1))

      expect { described_class.call! }.to raise_error(SystemExit)
      expect(logger).to have_received(:error).with(a_string_including('"error_class":"SystemExit"')).once
    end
  end

  def stub_environment_validation
    allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_environment!)
    allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_production_security!)
  end

  def scrubbed_env
    boot_env.merge(
      'HTML2RSS_ACCESS_TOKEN' => 'access-token',
      'HEALTH_CHECK_TOKEN' => 'health-token',
      'SENTRY_DSN' => sentry_dsn
    )
  end

  def expect_runtime_env_to_match_boot_values
    {
      secret_key: boot_secret_key,
      access_token: 'access-token',
      health_check_token: 'health-token',
      sentry_dsn: sentry_dsn
    }.each do |attribute, value|
      expect(Html2rss::Web::RuntimeEnv.public_send(attribute)).to eq(value)
    end
  end

  def expect_sensitive_env_during_validation # rubocop:disable Metrics/AbcSize
    allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_environment!).ordered do
      expect(ENV.fetch('HTML2RSS_SECRET_KEY', nil)).to eq(boot_secret_key)
      expect(ENV.fetch('HTML2RSS_ACCESS_TOKEN', nil)).to eq('access-token')
      expect(ENV.fetch('HEALTH_CHECK_TOKEN', nil)).to eq('health-token')
    end
    allow(Html2rss::Web::EnvironmentValidator).to receive(:validate_production_security!).ordered do
      expect(ENV.fetch('SENTRY_DSN', nil)).to eq(sentry_dsn)
    end
  end

  def expect_sensitive_env_to_be_scrubbed
    expect(ENV.fetch('HTML2RSS_SECRET_KEY', nil)).to be_nil
    expect(ENV.fetch('HTML2RSS_ACCESS_TOKEN', nil)).to be_nil
    expect(ENV.fetch('HEALTH_CHECK_TOKEN', nil)).to be_nil
    expect(ENV.fetch('SENTRY_DSN', nil)).to be_nil
  end

  def expect_sentry_to_be_configured
    expect(Bundler).to have_received(:require).with(:sentry)
    expect(Sentry.captured_config).to have_attributes(
      dsn: sentry_dsn,
      release: '2026-03-27+abc1234',
      send_default_pii: false,
      traces_sample_rate: 0,
      profiles_sample_rate: 0
    )
  end

  def build_fake_sentry
    captured_config = nil
    fake_logger = build_fake_sentry_logger
    config_factory = method(:build_fake_sentry_config)

    Module.new.tap do |fake_sentry|
      define_fake_sentry_accessors(fake_sentry, fake_logger, -> { captured_config })
      define_fake_sentry_init(fake_sentry, config_factory, ->(config) { captured_config = config })
    end
  end

  def define_fake_sentry_accessors(fake_sentry, fake_logger, captured_config)
    fake_sentry.define_singleton_method(:initialized?) { false }
    fake_sentry.define_singleton_method(:logger) { fake_logger }
    fake_sentry.define_singleton_method(:captured_config) { captured_config.call }
  end

  def define_fake_sentry_init(fake_sentry, config_factory, assign_config)
    fake_sentry.define_singleton_method(:init) do |&block|
      config = config_factory.call
      assign_config.call(config)
      block.call(config)
    end
  end

  def build_fake_sentry_logger
    Class.new do
      def info(*) = nil
    end.new
  end

  def build_fake_sentry_config
    Struct.new(
      :dsn, :environment, :send_default_pii, :release, :traces_sample_rate, :profiles_sample_rate,
      :before_send_log, :before_send_metric
    ).new(nil, nil, nil, nil, nil, nil, nil, nil)
  end
end
