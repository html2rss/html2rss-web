# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::LocalFeeds do
  include_context 'with a local feeds directory'

  describe '.find' do
    it 'serves a feed by registry.id and by alias', :aggregate_failures do
      place_feed('news.yml', feed_yaml(registry: { aliases: ['old-key'] }))

      expect(described_class.find('example.com/news')).to include(channel: include(url: 'https://example.com/news'))
      expect(described_class.find('old-key')).to eq(described_class.find('example.com/news'))
    end

    it 'picks up added files without a restart', :aggregate_failures do
      expect(described_class.find('example.com/news')).to be_nil

      place_feed('news.yml')

      expect(described_class.find('example.com/news')).not_to be_nil
    end

    it 'drops a removed file and picks up an edit', :aggregate_failures do
      path = place_feed('news.yml')
      described_class.find('example.com/news')
      File.write(path, feed_yaml(title: 'Renamed'))
      File.utime(Time.now + 5, Time.now + 5, path)

      expect(described_class.find('example.com/news').dig(:channel, :title)).to eq('Renamed')

      File.delete(path)
      expect(described_class.find('example.com/news')).to be_nil
    end

    it 'returns a copy callers cannot use to change the served config' do
      place_feed('news.yml')
      described_class.find('example.com/news')[:channel][:title] << ' changed'

      expect(described_class.find('example.com/news').dig(:channel, :title)).to eq('Example News')
    end

    it 'serves a feed without directory.title' do
      place_feed('news.yml', feed_yaml)

      expect(described_class.configs.fetch('example.com/news')).not_to have_key(:directory)
    end

    it 'lets an id outrank an alias of another feed' do
      place_feed('a.yml', feed_yaml(id: 'a.com/x', registry: { aliases: ['b.com/y'] }))
      place_feed('b.yml', feed_yaml(id: 'b.com/y'))

      expect(described_class.find('b.com/y').dig(:registry, :id)).to eq('b.com/y')
    end
  end

  describe 'scan throttle' do
    let(:clock) { [100.0] }

    before do
      stub_const('Html2rss::Web::LocalFeeds::CHECK_INTERVAL', 1.0)
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { clock.first }
      described_class.snapshot
    end

    it 'does no filesystem scan within the interval', :aggregate_failures do
      allow(Dir).to receive(:glob).and_call_original
      place_feed('news.yml')
      clock[0] += 0.5

      expect(described_class.find('example.com/news')).to be_nil
      expect(Dir).not_to have_received(:glob)
    end

    it 'picks up a new file once the interval has passed' do
      place_feed('news.yml')
      clock[0] += 1.5

      expect(described_class.find('example.com/news')).not_to be_nil
    end
  end

  describe 'one invalid feed' do
    before do
      place_feed('good.yml', feed_yaml(id: 'good.com/feed'))
      place_feed('bad.yml', "registry:\n  id: bad.com/feed\nchannel: nope\n")
      place_feed('garbage.yml', '{ not: yaml: at all')
      place_feed('noid.yml', feed_yaml(id: nil))
      place_feed('local.yml', feed_yaml(id: 'local.com/f', strategy: 'local_file'))
    end

    it 'is reported while the other feeds keep serving', :aggregate_failures do
      snapshot = described_class.snapshot

      expect(snapshot.configs.keys).to eq(['good.com/feed'])
      expect(snapshot.problems.map(&:path)).to contain_exactly('configs/bad.yml', 'configs/garbage.yml',
                                                               'configs/noid.yml', 'configs/local.yml')
      expect(snapshot.problems.find { it.path.end_with?('noid.yml') }.message).to include('registry.id')
    end

    it 'is logged once per change of the directory', :aggregate_failures do
      allow(Html2rss::Web::Observability).to receive(:failure)

      2.times { described_class.snapshot }

      expect(Html2rss::Web::Observability).to have_received(:failure)
        .with('feeds.local.invalid', hash_including(path: 'configs/bad.yml')).once
    end
  end

  describe 'duplicate registry.id' do
    it 'serves the first file and reports the second', :aggregate_failures do
      place_feed('a.yml', feed_yaml(title: 'First'))
      place_feed('b.yml', feed_yaml(title: 'Second'))

      snapshot = described_class.snapshot

      expect(snapshot.configs.fetch('example.com/news').dig(:channel, :title)).to eq('First')
      expect(snapshot.problems).to contain_exactly(have_attributes(path: 'configs/b.yml', message: /duplicate/))
    end
  end

  describe 'symlinks' do
    it 'rejects a feed file that resolves outside the feeds directory', :aggregate_failures do
      outside = File.join(Dir.mktmpdir('outside'), 'secret.yml')
      File.write(outside, feed_yaml(id: 'outside.com/feed'))
      FileUtils.mkdir_p(configs_dir)
      File.symlink(outside, File.join(configs_dir, 'link.yml'))

      snapshot = described_class.snapshot

      expect(snapshot.configs).to be_empty
      expect(snapshot.problems).to contain_exactly(have_attributes(message: /outside the feeds directory/))
    ensure
      FileUtils.rm_rf(File.dirname(outside))
    end

    it 'accepts a symlink that stays inside the feeds directory' do
      shared = File.join(feeds_dir, 'shared.yml')
      File.write(shared, feed_yaml)
      FileUtils.mkdir_p(configs_dir)
      File.symlink(shared, File.join(configs_dir, 'link.yml'))

      expect(described_class.snapshot.problems).to be_empty
    end
  end

  describe 'reading' do
    it 'reads each file once and parses those bytes', :aggregate_failures do
      path = place_feed('news.yml')
      allow(File).to receive(:read).and_call_original

      described_class.snapshot

      expect(File).to have_received(:read).with(File.realpath(path)).once
    end

    it 'treats a missing directory as empty', :aggregate_failures do
      FileUtils.rm_rf(feeds_dir)

      expect(described_class.snapshot.configs).to be_empty
      expect(described_class.snapshot.problems).to be_empty
    end
  end
end
