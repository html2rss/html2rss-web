# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'zeitwerk'

RSpec.describe Html2rss::Web::Boot::DevelopmentReloader do
  let(:loader) { instance_double(Zeitwerk::Loader, reload: nil) }
  let(:rack_app) { ->(_env) { [200, { 'Content-Type' => 'text/plain' }, ['ok']] } }
  let(:instance) { described_class.new(loader:, app_provider: -> { rack_app }) }

  before do
    stub_const('Html2rss::Web::LocalConfig', Class.new { def self.reload!(reason:); end })
    stub_const('Html2rss::Web::AccountManager', Class.new { def self.reload!(reason:); end })
    allow(Html2rss::Web::LocalConfig).to receive(:reload!)
    allow(Html2rss::Web::AccountManager).to receive(:reload!)
  end

  describe '#call' do
    it 'reloads code and cached config when watched files change', :aggregate_failures do
      previous_mtime = Time.utc(2026, 3, 15, 10, 0, 0)
      updated_mtime = Time.utc(2026, 3, 15, 10, 5, 0)

      instance.instance_variable_set(:@latest_mtime, previous_mtime)
      allow(instance).to receive(:current_mtime).and_return(updated_mtime)

      status, headers, body = instance.call({})

      expect(loader).to have_received(:reload).once
      expect(Html2rss::Web::LocalConfig).to have_received(:reload!).with(reason: 'code_reload').once
      expect(Html2rss::Web::AccountManager).to have_received(:reload!).with(reason: 'code_reload').once
      expect([status, headers['Content-Type'], body.each.to_a]).to eq([200, 'text/plain', ['ok']])
    end

    it 'does not reload when the watched tree is unchanged' do
      current_mtime = Time.utc(2026, 3, 15, 10, 0, 0)

      instance.instance_variable_set(:@latest_mtime, current_mtime)
      allow(instance).to receive(:current_mtime).and_return(current_mtime)

      instance.call({})

      expect(loader).not_to have_received(:reload)
    end

    it 'does not reload on the first request after boot', :aggregate_failures do
      instance.call({})
      instance.call({})

      expect(loader).not_to have_received(:reload)
    end

    it 'reloads only once per change and remembers the new mtime', :aggregate_failures do
      instance.instance_variable_set(:@latest_mtime, Time.utc(2026, 3, 15, 10, 0, 0))
      allow(instance).to receive(:current_mtime).and_return(Time.utc(2026, 3, 15, 10, 5, 0))

      2.times { instance.call({}) }

      expect(loader).to have_received(:reload).once
      expect(instance.instance_variable_get(:@latest_mtime)).to eq(Time.utc(2026, 3, 15, 10, 5, 0))
    end

    it 'serializes reload and app lookup behind the mutex' do
      mutex = nil
      owned = nil
      provider = lambda do
        owned = mutex.owned?
        rack_app
      end
      reloader = described_class.new(loader:, app_provider: provider)
      mutex = reloader.instance_variable_get(:@reload_mutex)

      reloader.call({})

      expect(owned).to be(true)
    end

    it 'hands the env to the app returned by the provider' do
      seen = nil
      app = lambda do |env|
        seen = env
        [204, {}, []]
      end

      status, = described_class.new(loader:, app_provider: -> { app }).call({ 'a' => 1 })

      expect([status, seen]).to eq([204, { 'a' => 1 }])
    end
  end

  describe '#current_mtime' do
    it 'returns the newest mtime of existing watched files, skipping missing paths and directories', :aggregate_failures do
      Dir.mktmpdir do |dir|
        old = File.join(dir, 'old.rb')
        new = File.join(dir, 'new.rb')
        File.write(old, '')
        File.write(new, '')
        older = File.join(dir, 'older.rb')
        File.write(older, '')
        File.utime(Time.utc(2025, 1, 1), Time.utc(2025, 1, 1), older)
        File.utime(Time.utc(2026, 1, 1), Time.utc(2026, 1, 1), old)
        File.utime(Time.utc(2026, 2, 1), Time.utc(2026, 2, 1), new)
        allow(instance).to receive(:watched_files).and_return([old, new, older, File.join(dir, 'missing.rb'), dir])

        expect(instance.send(:current_mtime)).to eq(Time.utc(2026, 2, 1))
      end
    end

    it 'falls back to the epoch when nothing is watched' do
      allow(instance).to receive(:watched_files).and_return([])

      expect(instance.send(:current_mtime)).to eq(Time.at(0))
    end
  end

  describe '#watched_files' do
    let(:root) { File.expand_path('../../../..', __dir__) }
    let(:files) { instance.send(:watched_files) }

    it 'covers app code, config and the rack entrypoints', :aggregate_failures do
      expect(files).to include(File.join(root, 'app.rb'), File.join(root, 'config.ru'),
                               File.join(root, 'app/web/boot.rb'))
      expect(files.grep(%r{/config/.*\.yml\z})).not_to be_empty
      expect(files.grep(%r{/config/.*\.rb\z})).not_to be_empty
    end

    it 'only lists existing files under the project root' do
      expect(files).to all(satisfy { |path| path.start_with?("#{root}/") && File.exist?(path) })
    end
  end

  describe '#reset_runtime_caches!' do
    it 'reloads local config and accounts with the code_reload reason', :aggregate_failures do
      instance.send(:reset_runtime_caches!)

      expect(Html2rss::Web::LocalConfig).to have_received(:reload!).with(reason: 'code_reload').once
      expect(Html2rss::Web::AccountManager).to have_received(:reload!).with(reason: 'code_reload').once
    end
  end
end
