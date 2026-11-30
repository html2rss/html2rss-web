# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Boot::Sentry do
  let(:sentry_dsn) { 'https://example@sentry.invalid/1' }
  let(:captured_config) do
    Class.new do
      attr_accessor :dsn, :environment, :send_default_pii, :release,
                    :traces_sample_rate, :profiles_sample_rate,
                    :before_send_log, :before_send_metric
    end.new
  end
  let(:captured_scope) do
    Class.new do
      attr_reader :tags

      def initialize
        @tags = {}
      end

      def set_tags(**tags)
        @tags = tags
      end
    end.new
  end
  let(:initialized) { false }
  let(:fake_sentry) do
    config = captured_config
    scope = captured_scope
    initialized_value = initialized

    Module.new.tap do |mod|
      mod.define_singleton_method(:initialized?) { initialized_value }
      mod.define_singleton_method(:init) { |&block| block.call(config) }
      mod.define_singleton_method(:configure_scope) { |&block| block.call(scope) }
    end
  end

  before do
    stub_const('Sentry', fake_sentry)
  end

  def stub_runtime_env_for_sentry(rack_env)
    allow(Html2rss::Web::RuntimeEnv).to receive_messages(
      sentry_enabled?: true,
      sentry_dsn: sentry_dsn,
      rack_env: rack_env,
      build_tag: '2026-03-27',
      git_sha: 'abc1234'
    )
  end

  describe '.configure!' do
    before do
      allow(Bundler).to receive(:require)
      allow(described_class).to receive(:require).with('sentry-ruby').and_return(true)
      allow(described_class).to receive(:initialize_sentry!)
    end

    it 'loads the sentry group and initializes Sentry when enabled', :aggregate_failures do
      allow(described_class).to receive(:configure?).and_return(true)

      described_class.configure!

      expect(Bundler).to have_received(:require).with(:sentry)
      expect(described_class).to have_received(:require).with('sentry-ruby')
      expect(described_class).to have_received(:initialize_sentry!).once
    end

    it 'does nothing when Sentry should not be configured', :aggregate_failures do
      allow(described_class).to receive(:configure?).and_return(false)

      described_class.configure!

      expect(Bundler).not_to have_received(:require)
      expect(described_class).not_to have_received(:initialize_sentry!)
    end
  end

  describe '.configure?' do
    [[true, false, true], [true, true, false], [false, false, false],
     [false, true, false]].each do |enabled, ready, want|
      it "is #{want} when enabled=#{enabled} and initialized=#{ready}" do
        allow(Html2rss::Web::RuntimeEnv).to receive(:sentry_enabled?).and_return(enabled)
        allow(described_class).to receive(:sentry_initialized?).and_return(ready)

        expect(described_class.send(:configure?)).to be(want)
      end
    end
  end

  describe '.sentry_initialized?' do
    context 'when Sentry is not loaded' do
      before { hide_const('Sentry') }

      it 'is false' do
        expect(described_class.send(:sentry_initialized?)).to be(false)
      end
    end

    context 'when Sentry is loaded but not initialized' do
      it('is false') { expect(described_class.send(:sentry_initialized?)).to be(false) }
    end

    context 'when Sentry is initialized' do
      let(:initialized) { true }

      it('is true') { expect(described_class.send(:sentry_initialized?)).to be(true) }
    end
  end

  describe '.initialize_sentry!' do
    it 'configures release, environment, and scope tags when a dsn is present', :aggregate_failures do
      stub_runtime_env_for_sentry('production')
      described_class.send(:initialize_sentry!)

      expect(captured_config).to have_attributes(dsn: sentry_dsn, environment: 'production',
                                                 release: '2026-03-27+abc1234')
      expect(captured_scope.tags).to eq(release: '2026-03-27+abc1234', environment: 'production')
    end
  end

  describe '.apply_settings' do
    it 'sets exception-only, PII-free settings', :aggregate_failures do
      stub_runtime_env_for_sentry('staging')
      described_class.send(:apply_settings, captured_config)

      expect(captured_config).to have_attributes(
        dsn: sentry_dsn, environment: 'staging', send_default_pii: false, release: '2026-03-27+abc1234',
        traces_sample_rate: 0, profiles_sample_rate: 0
      )
    end

    it 'drops SDK logs and metrics' do
      stub_runtime_env_for_sentry('staging')
      allow(described_class).to receive(:drop_sdk_logs_and_metrics!)

      described_class.send(:apply_settings, captured_config)

      expect(described_class).to have_received(:drop_sdk_logs_and_metrics!).with(captured_config)
    end
  end

  describe '.drop_sdk_logs_and_metrics!' do
    it 'drops SDK logs and metrics so intake stays exception-only', :aggregate_failures do
      described_class.send(:drop_sdk_logs_and_metrics!, captured_config)

      expect(captured_config.before_send_log.call(Object.new)).to be_nil
      expect(captured_config.before_send_metric.call(Object.new)).to be_nil
    end
  end

  describe '.release_name' do
    it 'joins build tag and git sha' do
      stub_runtime_env_for_sentry('production')

      expect(described_class.send(:release_name)).to eq('2026-03-27+abc1234')
    end
  end

  describe '.apply_scope_tags!' do
    it 'tags the scope with release and environment' do
      stub_runtime_env_for_sentry('production')
      described_class.send(:apply_scope_tags!)

      expect(captured_scope.tags).to eq(release: '2026-03-27+abc1234', environment: 'production')
    end

    it 'does not abort boot when Sentry fails to tag the scope' do
      stub_runtime_env_for_sentry('production')
      allow(Sentry).to receive(:configure_scope).and_raise(RuntimeError, 'boom')

      expect { described_class.send(:apply_scope_tags!) }.not_to raise_error
    end
  end
end
