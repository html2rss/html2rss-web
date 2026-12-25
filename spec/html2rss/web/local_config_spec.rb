# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'
require 'tempfile'
require 'tmpdir'

RSpec.describe Html2rss::Web::LocalConfig do
  let(:empty_snapshot) { Html2rss::Web::ConfigSnapshot::Snapshot.new(global: {}, feeds: {}, accounts: []) }

  def titles_for(*names)
    names.map { |name| described_class.find(name)[:title] }
  end

  def with_config_file(contents)
    Tempfile.create(['feeds', '.yml']) do |file|
      write_config(file, contents)
      stub_const("#{described_class}::CONFIG_FILE", file.path)
      yield file
    end
  end

  def write_config(file, contents)
    file.rewind
    file.truncate(0)
    file.write(contents)
    file.flush
  end

  def account_token(snapshot)
    snapshot.accounts.first.token
  end

  before do
    described_class.reload!
  end

  describe '.find' do
    it 'accepts symbol names and leading slashes' do
      allow(described_class).to receive(:snapshot).and_return(
        Html2rss::Web::ConfigSnapshot.load({ feeds: { example: { title: 'Example' } } })
      )

      expect(described_class.find(:'/example.rss')).to eq({ title: 'Example' })
    end

    it 'returns a copy of the local feed config' do
      snapshot = Html2rss::Web::ConfigSnapshot.load({ feeds: { example: { title: 'Example' } } })
      allow(described_class).to receive(:snapshot).and_return(snapshot)

      described_class.find('example')[:title] << ' changed'

      expect(snapshot.feeds[:example].raw[:title]).to eq('Example')
    end

    it 'raises NotFound when the embedded catalog does not know the feed' do
      allow(Html2rss::Configs).to receive(:find_by_name).and_raise(Html2rss::Configs::ConfigNotFound)
      allow(described_class).to receive(:snapshot).and_return(empty_snapshot)

      expect { described_class.find('a.com/missing') }
        .to raise_error(described_class::NotFound, "Did not find local feed config at 'a.com/missing'")
    end

    it 'returns a copy of the embedded config' do
      unless defined?(Html2rss::Configs::ConfigNotFound)
        stub_const('Html2rss::Configs::ConfigNotFound', Class.new(StandardError))
      end
      embedded = { title: 'Embedded' }
      allow(Html2rss::Configs).to receive(:find_by_name).with('a.com/b').and_return(embedded)
      allow(described_class).to receive(:snapshot).and_return(empty_snapshot)

      described_class.find('a.com/b')[:title] << ' changed'

      expect(embedded[:title]).to eq('Embedded')
    end

    it 'strips feed extensions before lookup' do
      allow(described_class).to receive(:snapshot).and_return(
        Html2rss::Web::ConfigSnapshot::Snapshot.new(
          global: {},
          feeds: {
            example: Html2rss::Web::ConfigSnapshot::FeedConfig.new(name: :example, raw: { title: 'Example' })
          },
          accounts: []
        )
      )

      expect(titles_for('example.json', 'example.rss', 'example.xml')).to eq(%w[Example Example Example])
    end

    it 'falls back to embedded configs when the feed is not in local yaml' do
      stub_const('Html2rss::Configs', Module.new do
        def self.find_by_name(_name); end
      end)
      stub_const('Html2rss::Configs::ConfigNotFound', Class.new(StandardError))
      allow(Html2rss::Configs)
        .to receive(:find_by_name)
        .with('support.apple.com/en_gb_ht201222')
        .and_return({ channel: { title: 'Apple security releases' } })
      allow(described_class).to receive(:snapshot).and_return(empty_snapshot)

      config = described_class.find('support.apple.com/en_gb_ht201222.rss')

      expect(config).to include(channel: { title: 'Apple security releases' })
    end

    it 'returns not found for malformed embedded config paths instead of depending on gem error messages' do
      stub_const('Html2rss::Configs', Module.new do
        def self.find_by_name(_name); end
      end)
      stub_const('Html2rss::Configs::ConfigNotFound', Class.new(StandardError))
      allow(Html2rss::Configs).to receive(:find_by_name)
      allow(described_class).to receive(:snapshot).and_return(empty_snapshot)

      expect { described_class.find('/broken-name.rss') }
        .to raise_error(described_class::NotFound, "Did not find local feed config at 'broken-name'")
      expect(Html2rss::Configs).not_to have_received(:find_by_name)
    end
  end

  describe '.feeds and .global' do
    let(:snapshot) do
      Html2rss::Web::ConfigSnapshot.load(
        { auth: { accounts: [{ username: 'a', token: 't' }] }, feeds: { example: { title: 'Example' } } }
      )
    end

    before { allow(described_class).to receive(:snapshot).and_return(snapshot) }

    it 'returns independent copies of the feeds', :aggregate_failures do
      feeds = described_class.feeds
      feeds[:example][:title] << ' changed'

      expect(feeds.keys).to eq([:example])
      expect(snapshot.feeds[:example].raw[:title]).to eq('Example')
    end

    it 'returns an independent copy of the global config', :aggregate_failures do
      global = described_class.global
      global[:auth][:accounts].first[:token] << 'x'

      expect(global).to include(:auth)
      expect(snapshot.global[:auth][:accounts].first[:token]).to eq('t')
    end
  end

  describe '.snapshot' do
    let(:yaml_fixture) do
      {
        auth: { accounts: [{ username: 'alice', token: 'token-1', allowed_urls: ['*'] }] },
        feeds: {}
      }
    end

    it 'synchronizes snapshot loading on the config mutex' do
      described_class.instance_variable_get(:@mutex).synchronize do
        expect { described_class.snapshot }.to raise_error(ThreadError, /deadlock/)
      end
    end

    it 'builds typed account models from configuration' do
      allow(described_class).to receive(:load_yaml).and_return(yaml_fixture)
      described_class.reload!

      expect(described_class.snapshot.accounts.first.username).to eq('alice')
    end

    it 'evaluates ERB before parsing YAML so runtime helpers become effective config' do
      with_config_file(erb_backed_config) do
        ClimateControl.modify('HTML2RSS_ACCESS_TOKEN' => 'runtime-access-token') do
          described_class.reload!
          expect(account_token(described_class.snapshot)).to eq('runtime-access-token')
        end
      end
    end
  end

  describe '.reload!' do
    it 'reports the default reason', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:success)

      described_class.reload!

      expect(Html2rss::Web::Observability).to have_received(:success)
        .with('cache.lifecycle', component: 'local_config', event: 'reload', reason: 'manual')
    end
  end

  describe '.reload! (memo)' do
    it 'drops the memoized snapshot' do
      with_config_file(config_for('tok')) do
        first = described_class.snapshot
        described_class.reload!

        expect(described_class.snapshot).not_to equal(first)
      end
    end
  end

  describe '.reload! (locking)' do
    it 'synchronizes on the config mutex' do
      described_class.instance_variable_get(:@mutex).synchronize do
        expect { described_class.reload! }.to raise_error(ThreadError, /deadlock/)
      end
    end
  end

  describe '.load_yaml' do
    it 'raises NotFound when the config file is missing' do
      %w[CONFIG_FILE LEGACY_CONFIG_FILE DEFAULT_CONFIG_FILE].each do |name|
        stub_const("#{described_class}::#{name}", "/nonexistent/#{name}.yml")
      end

      expect { described_class.load_yaml }
        .to raise_error(described_class::NotFound, %r{\AConfiguration file not found: .*/nonexistent/CONFIG_FILE\.yml})
    end

    it 'trims ERB lines marked with a dash' do
      yaml = "<%- value = 'dash-token' -%>\nauth:\n  accounts:\n    - username: a\n      token: <%= value %>\n"
      with_config_file(yaml) do
        expect(described_class.load_yaml.dig(:auth, :accounts, 0, :token)).to eq('dash-token')
      end
    end

    it 'returns a frozen hash', :aggregate_failures do
      with_config_file(config_for('tok')) do
        expect(described_class.load_yaml).to be_frozen
        expect(described_class.load_yaml).to include(:auth)
      end
    end
  end

  describe '.load_snapshot' do
    it 'wraps shape errors in InvalidConfig' do
      with_config_file("auth:\n  accounts:\n    - username: only\nfeeds: {}\n") do
        expect { described_class.load_snapshot }
          .to raise_error(described_class::InvalidConfig, /Invalid local config: key not found: :token/)
      end
    end

    it 'reparses current config without mutating the memoized runtime snapshot', :aggregate_failures do
      with_config_file(config_for('cached-token')) do |file|
        described_class.reload!

        cached_snapshot = described_class.snapshot

        write_config(file, config_for('fresh-token'))

        expect(described_class.load_snapshot).to have_attributes(
          accounts: contain_exactly(have_attributes(token: 'fresh-token'))
        )
        expect(account_token(described_class.snapshot)).to eq('cached-token')
        expect(account_token(cached_snapshot)).to eq('cached-token')
      end
    end
  end

  describe 'the shipped default config' do
    def shipped_usernames(token)
      ClimateControl.modify('HEALTH_CHECK_TOKEN' => token) do
        config = described_class.load_yaml(described_class::DEFAULT_CONFIG_FILE)
        config.dig(:auth, :accounts).map { it[:username] }
      end
    end

    it 'has a health-check account only when HEALTH_CHECK_TOKEN is set', :aggregate_failures do
      expect(shipped_usernames('health-token-0123456789')).to eq(%w[admin health-check])
      expect(shipped_usernames(nil)).to eq(%w[admin])
      expect(shipped_usernames(' ')).to eq(%w[admin])
    end
  end

  def erb_backed_config
    <<~YAML
      auth:
        accounts:
          - username: admin
            token: <%= Html2rss::Web::RuntimeEnv.admin_access_token %>
            allowed_urls:
              - "*"
      feeds: {}
    YAML
  end

  def config_for(token)
    <<~YAML
      auth:
        accounts:
          - username: admin
            token: #{token}
            allowed_urls:
              - "*"
      feeds: {}
    YAML
  end
  describe 'local feeds directory' do
    include_context 'with a local feeds directory'

    let(:inline_config) do
      "feeds:\n  clash:\n    title: Inline\n    channel: { url: 'https://inline.test' }\n"
    end

    it 'serves feeds: entries and directory feeds side by side', :aggregate_failures do
      place_feed('news.yml', feed_yaml(registry: { aliases: ['clash'] }))

      with_config_file(inline_config.sub('clash', 'inline-only')) do
        expect(described_class.find('inline-only')[:title]).to eq('Inline')
        expect(described_class.find('example.com/news').dig(:channel, :title)).to eq('Example News')
      end
    end

    it 'lets the feeds: key win a name clash with the directory', :aggregate_failures do
      place_feed('news.yml', feed_yaml(registry: { aliases: ['clash'] }))

      with_config_file(inline_config) do
        expect(described_class.find('clash')[:title]).to eq('Inline')
        expect(described_class.find('example.com/news')).not_to be_nil
      end
    end
  end

  describe '.config_path' do
    it 'reads config.yml first, then feeds.yml, then the shipped defaults', :aggregate_failures do
      Dir.mktmpdir do |dir|
        paths = %w[CONFIG_FILE LEGACY_CONFIG_FILE DEFAULT_CONFIG_FILE].to_h do |name|
          [name, File.join(dir, "#{name}.yml").tap { stub_const("#{described_class}::#{name}", it) }]
        end
        File.write(paths['DEFAULT_CONFIG_FILE'], '{}')
        expect(described_class.config_path).to eq(paths['DEFAULT_CONFIG_FILE'])

        File.write(paths['LEGACY_CONFIG_FILE'], '{}')
        expect(described_class.config_path).to eq(paths['LEGACY_CONFIG_FILE'])

        File.write(paths['CONFIG_FILE'], '{}')
        expect(described_class.config_path).to eq(paths['CONFIG_FILE'])
      end
    end
  end
end
