# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Boot do
  describe '.loader' do
    it 'is set up with a memoized loader', :aggregate_failures do
      expect(described_class.loader).to be_a(Zeitwerk::Loader)
      expect(described_class.loader).to equal(described_class.loader)
    end

    context 'when no loader was built yet' do
      let(:built) { instance_double(Zeitwerk::Loader) }
      let!(:original) { described_class.instance_variable_get(:@loader) }

      before do
        described_class.instance_variable_set(:@loader, nil)
        allow(described_class).to receive(:build_loader).and_return(built)
      end

      after { described_class.instance_variable_set(:@loader, original) }

      it 'builds the loader once and memoizes it', :aggregate_failures do
        expect(described_class.loader).to equal(built)
        expect(described_class.loader).to equal(built)
        expect(described_class).to have_received(:build_loader).once
      end
    end
  end

  describe '.setup!' do
    it 'returns the existing loader once set up without rebuilding' do
      expect(described_class.setup!).to equal(described_class.loader)
    end
  end

  describe '.setup! (first run)' do
    let(:loader) { instance_double(Zeitwerk::Loader, setup: nil, enable_reloading: nil) }

    let!(:original) { described_class.instance_variable_get(:@loader) }

    before { described_class.instance_variable_set(:@loader, loader) }

    after { described_class.instance_variable_set(:@loader, original) }

    it 'sets up the loader once without reloading by default', :aggregate_failures do
      expect(described_class.setup!).to equal(loader)
      expect(loader).to have_received(:setup)
      expect(loader).not_to have_received(:enable_reloading)
    end

    it 'loads the app version before setting up the loader' do
      allow(described_class).to receive(:require_relative)

      described_class.setup!

      expect(described_class).to have_received(:require_relative).with('../../config/version')
    end

    it 'enables reloading before setting up and returns the loader in setup_reloading!', :aggregate_failures do
      expect(described_class.setup_reloading!).to equal(loader)
      expect(loader).to have_received(:enable_reloading).ordered
      expect(loader).to have_received(:setup).ordered
    end
  end

  describe 'loader configuration' do
    let(:app_root) { File.expand_path('../../../app', __dir__) }
    let(:inflector) { instance_double(Zeitwerk::Inflector, inflect: nil) }
    let(:fresh) do
      instance_double(Zeitwerk::Loader, push_dir: nil, collapse: nil, inflector:)
    end

    before { allow(Zeitwerk::Loader).to receive(:new).and_return(fresh) }

    it 'returns the configured loader, mapping app/ onto the Html2rss namespace', :aggregate_failures do
      expect(described_class.send(:build_loader)).to equal(fresh)
      expect(described_class.send(:app_root)).to eq(app_root)
      expect(fresh).to have_received(:push_dir).with(app_root, namespace: Html2rss)
    end

    it 'collapses exactly the flat utility directories', :aggregate_failures do
      described_class.send(:build_loader)
      dirs = %w[config errors request security telemetry].map { File.join(app_root, 'web', it) }

      expect(described_class.send(:collapsed_web_dirs)).to eq(dirs)
      dirs.each { |dir| expect(fresh).to have_received(:collapse).with(dir) }
      expect(fresh).to have_received(:collapse).exactly(dirs.size).times
    end

    it 'inflects api_v1 as ApiV1 and cli as CLI' do
      described_class.send(:build_loader)

      expect(inflector).to have_received(:inflect).with('api_v1' => 'ApiV1', 'cli' => 'CLI')
    end
  end

  describe '.eager_load! / .reload!' do
    it 'delegate to the loader', :aggregate_failures do
      loader = instance_double(Zeitwerk::Loader, eager_load: :loaded, reload: :reloaded)
      allow(described_class).to receive(:loader).and_return(loader)

      expect(described_class.eager_load!).to eq(:loaded)
      expect(described_class.reload!).to eq(:reloaded)
    end
  end
end
