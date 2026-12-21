# frozen_string_literal: true

require 'spec_helper'
require 'tempfile'

RSpec.describe Html2rss::Web::CLI do
  include_context 'with a local feeds directory'

  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  # The temp directory shares its parent's mount; examples about the volume check set this to false.
  let(:own_mount) { true }

  after { Html2rss::Web::AppLogger.reset_logger! }

  before { allow(Html2rss::Web::LocalFeeds).to receive(:own_mount?).and_return(own_mount) }

  def run(*argv) = described_class.run(argv, out:, err:)

  def source_file(yaml, name: 'feed.yml')
    path = File.join(Dir.mktmpdir('source'), name)
    File.write(path, yaml)
    path
  end

  describe 'registry add' do
    it 'validates, stores and serves the feed without a restart', :aggregate_failures do
      expect(Html2rss::Web::LocalFeeds.find('example.com/news')).to be_nil
      expect(run('registry', 'add', source_file(feed_yaml))).to eq(0)
      expect(Html2rss::Web::LocalConfig.find('example.com/news').dig(:channel, :url)).to eq('https://example.com/news')
      expect(out.string).to include('/example.com/news.rss')
    end

    it 'rejects an invalid feed with a message and writes nothing', :aggregate_failures do
      path = source_file("registry:\n  id: bad.com/feed\nchannel: nope\n")

      expect(run('registry', 'add', path)).to eq(1)
      expect(err.string).to include('Not added')
      expect(Dir.glob(File.join(feeds_dir, '**', '*')).select { File.file?(it) }).to be_empty
    end

    it 'derives registry.id from the channel URL and says so', :aggregate_failures do
      expect(run('registry', 'add', source_file(feed_yaml(id: nil)))).to eq(0)
      expect(out.string).to include('using example.com/news')
      expect(File).to exist(File.join(configs_dir, 'example.com/news.yml'))
    end

    it 'falls back to the file name when the URL yields no id', :aggregate_failures do
      allow(Html2rss::FeedsDirectory::FeedId).to receive(:default).and_return('')

      expect(run('registry', 'add', source_file(feed_yaml(id: nil), name: 'My Feed.yml'))).to eq(0)
      expect(out.string).to include('using my-feed')
    end

    it 'reads stdin for -', :aggregate_failures do
      allow($stdin).to receive(:read).and_return(feed_yaml)

      expect(run('registry', 'add', '-')).to eq(0)
      expect(Html2rss::Web::LocalFeeds.find('example.com/news')).not_to be_nil
    end

    it 'does not require directory.title' do
      run('registry', 'add', source_file(feed_yaml))

      expect(Html2rss::Web::LocalFeeds.find('example.com/news')).not_to be_nil
    end

    it 'refuses an existing id unless --force is given', :aggregate_failures do
      path = source_file(feed_yaml)
      run('registry', 'add', path)

      expect(run('registry', 'add', path)).to eq(1)
      expect(err.string).to include('Not added', 'example.com/news already exists', '--force')
      expect(run('registry', 'add', path, '--force')).to eq(0)
    end

    it 'needs a file argument', :aggregate_failures do
      expect(run('registry', 'add')).to eq(1)
      expect(err.string).to include('Usage')
    end
  end

  describe 'registry status' do
    it 'lists served feeds and invalid files', :aggregate_failures do
      place_feed('good.yml')
      place_feed('bad.yml', "registry:\n  id: bad.com/feed\nchannel: nope\n")

      expect(run('registry', 'status')).to eq(0)
      expect(out.string).to include('ok       example.com/news', 'invalid  configs/bad.yml', '1 served, 1 invalid')
    end

    it 'names directory feeds that a feeds: entry shadows' do
      place_feed('news.yml', feed_yaml(registry: { aliases: ['clash'] }))
      allow(Html2rss::Web::LocalConfig).to receive(:feeds).and_return(clash: {})

      run('registry', 'status')

      expect(out.string).to include('shadowed clash')
    end
  end

  describe 'registry import-feeds-yml' do
    let(:config_file) do
      source_file(<<~YAML)
        auth:
          accounts:
            - username: extra
              token: secret
              allowed_urls: ['*']
        headers:
          User-Agent: custom
        stylesheets:
          - href: /custom.css
        feeds:
          oldkey:
            channel:
              url: https://example.com/news
              title: Example
            selectors:
              items: { selector: li }
              title: { selector: a }
      YAML
    end

    it 'previews by default and writes nothing', :aggregate_failures do
      expect(run('registry', 'import-feeds-yml', config_file)).to eq(0)
      expect(out.string).to include('oldkey -> example.com/news', 'Preview only')
      expect(File).not_to exist(configs_dir)
    end

    it 'writes with --apply and keeps the old URL through registry.aliases', :aggregate_failures do
      expect(run('registry', 'import-feeds-yml', config_file, '--apply')).to eq(0)
      expect(Html2rss::Web::LocalFeeds.find('oldkey')).to eq(Html2rss::Web::LocalFeeds.find('example.com/news'))
      expect(Html2rss::Web::LocalFeeds.find('oldkey').dig(:registry, :aliases)).to eq(['oldkey'])
    end

    it 'refuses existing ids without --force and replaces them with it', :aggregate_failures do
      run('registry', 'import-feeds-yml', config_file, '--apply')
      err.truncate(0)

      expect(run('registry', 'import-feeds-yml', config_file, '--apply')).to eq(1)
      expect(err.string).to include('example.com/news already exist', '--force')
      expect(run('registry', 'import-feeds-yml', config_file, '--apply', '--force')).to eq(0)
    end

    it 'writes none of a batch when one id already exists', :aggregate_failures do
      run('registry', 'import-feeds-yml', config_file, '--apply')
      batch = source_file("feeds:\n  fresh:\n    channel: { url: 'https://b.test/y' }\n  again:\n    " \
                          "channel: { url: 'https://example.com/news' }\n")

      expect(run('registry', 'import-feeds-yml', batch, '--apply')).to eq(1)
      expect(Html2rss::Web::LocalFeeds.find('b.test/y')).to be_nil
    end

    it 'leaves accounts, headers and stylesheets in the file without warning', :aggregate_failures do
      before = File.read(config_file)

      run('registry', 'import-feeds-yml', config_file, '--apply')

      expect(File.read(config_file)).to eq(before)
      expect(out.string + err.string).not_to match(/account|header|stylesheet|dropped|not migrated/i)
    end

    context 'with an invalid feed among valid ones' do
      def feeds_file(broken_channel) = source_file(<<~YAML)
        feeds:
          ok: { channel: { url: 'https://a.test/x' }, selectors: { items: { selector: li } } }
          broken: { channel: #{broken_channel}, selectors: { items: { selector: li } } }
          dup: { channel: { url: 'https://a.test/x' }, selectors: { items: { selector: li } } }
      YAML

      def first_run = @first_run ||= source_file(<<~YAML)
        feeds:
          first: { channel: { url: 'https://a.test/x' }, selectors: nope }
          second: { channel: { url: 'https://a.test/x' }, selectors: { items: { selector: li } } }
      YAML

      def only_fixed = @only_fixed ||= source_file(<<~YAML)
        feeds:
          first: { channel: { url: 'https://a.test/x' }, selectors: { items: { selector: li } } }
      YAML

      def path = @path ||= feeds_file('nope')
      def fixed = @fixed ||= feeds_file("{ url: 'https://c.test/z' }")

      it 'previews the invalid feed as skipped with its error and exits 0', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', path)).to eq(0)
        expect(out.string).to include('ok -> a.test/x', 'broken: SKIPPED invalid', 'stays in feeds:')
      end

      it 'writes the valid feeds, lists the invalid one and exits 1', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', path, '--apply')).to eq(1)
        expect(Html2rss::Web::LocalFeeds.configs.keys).to contain_exactly('a.test/x', 'dup')
        expect(out.string).to include('Imported 2 feeds', 'broken: SKIPPED invalid')
        expect(err.string).to include('1 invalid feed was not imported. Fix it in the config file')
      end

      it 'keeps the ids stable when the invalid feed is fixed and imported with --force', :aggregate_failures do
        run('registry', 'import-feeds-yml', path, '--apply')
        err.truncate(0)

        expect(run('registry', 'import-feeds-yml', fixed, '--apply', '--force')).to eq(0)
        expect(Html2rss::Web::LocalFeeds.configs.keys).to contain_exactly('a.test/x', 'dup', 'c.test/z')
      end

      it 'imports the fixed feed alone without --force and leaves stored feeds untouched', :aggregate_failures do
        run('registry', 'import-feeds-yml', first_run, '--apply')
        stored = File.join(configs_dir, 'second.yml')
        File.write(stored, edited = File.read(stored).sub('selector: li', 'selector: article'))

        expect(run('registry', 'import-feeds-yml', only_fixed, '--apply')).to eq(0)
        expect(Html2rss::Web::LocalFeeds.configs.keys).to contain_exactly('a.test/x', 'second')
        expect(File.read(stored)).to eq(edited)
      end

      it 'refuses the rerun without --force while the stored feeds are still in feeds:', :aggregate_failures do
        run('registry', 'import-feeds-yml', path, '--apply')
        err.truncate(0)

        expect(run('registry', 'import-feeds-yml', fixed, '--apply')).to eq(1)
        expect(err.string).to include('already exist', '--force')
        expect(Html2rss::Web::LocalFeeds.find('c.test/z')).to be_nil
      end

      it 'reserves the id of an invalid feed for the first feed of that URL', :aggregate_failures do
        taken = source_file(<<~YAML)
          feeds:
            first:
              channel: { url: 'https://a.test/x' }
              selectors: nope
            second:
              channel: { url: 'https://a.test/x' }
              selectors: { items: { selector: li } }
        YAML

        run('registry', 'import-feeds-yml', taken, '--apply')

        expect(Html2rss::Web::LocalFeeds.configs.keys).to eq(['second'])
        expect(out.string).to include('first: SKIPPED invalid')
      end

      it 'writes nothing on a collision even with an invalid feed', :aggregate_failures do
        run('registry', 'import-feeds-yml', config_file, '--apply')
        stored = source_file("feeds:\n  ok: { channel: { url: 'https://example.com/news' }, " \
                             "selectors: { items: { selector: li } } }\n")
        clash = source_file(File.read(path).sub("'https://a.test/x'", "'https://example.com/news'"))
        err.truncate(0)
        run('registry', 'import-feeds-yml', stored, '--apply', '--force')

        expect(run('registry', 'import-feeds-yml', clash, '--apply')).to eq(1)
        expect(err.string).to include('already exist')
        expect(Html2rss::Web::LocalFeeds.find('dup')).to be_nil
      end
    end

    it 'writes nothing and exits 1 when every feed is invalid', :aggregate_failures do
      path = source_file("feeds:\n  broken:\n    channel: nope\n")

      expect(run('registry', 'import-feeds-yml', path, '--apply')).to eq(1)
      expect(out.string).to include('broken: SKIPPED invalid', 'Nothing to import')
      expect(File).not_to exist(configs_dir)
    end

    context 'when the feeds directory is not a volume' do
      let(:own_mount) { false }

      it 'refuses --apply and writes nothing', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', config_file, '--apply')).to eq(1)
        expect(err.string).to include('not a volume', 'feeds:/app/data/feeds', '--ephemeral')
        expect(File).not_to exist(configs_dir)
      end

      it 'imports with --ephemeral', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', config_file, '--apply', '--ephemeral')).to eq(0)
        expect(Html2rss::Web::LocalFeeds.find('oldkey')).not_to be_nil
      end

      it 'still previews' do
        expect(run('registry', 'import-feeds-yml', config_file)).to eq(0)
      end

      it 'makes registry add warn on stderr and still save', :aggregate_failures do
        expect(run('registry', 'add', source_file(feed_yaml))).to eq(0)
        expect(err.string).to include('not a volume')
        expect(Html2rss::Web::LocalFeeds.find('example.com/news')).not_to be_nil
      end
    end

    it 'skips a feed with no derivable id and an invalid key instead of aborting', :aggregate_failures do
      path = source_file("feeds:\n  good:\n    channel: { url: 'https://a.test/x' }\n    selectors:\n      " \
                         "items: { selector: li }\n  'Bad Key!':\n    selectors:\n      items: { selector: li }\n")

      expect(run('registry', 'import-feeds-yml', path, '--apply')).to eq(0)
      expect(out.string).to include('Skipped Bad Key!')
      expect(Html2rss::Web::LocalFeeds.configs.keys).to eq(['a.test/x'])
    end

    it 'says ERB control lines need a manual import', :aggregate_failures do
      path = source_file("feeds:\n<% if true %>\n  a:\n    channel: { url: 'https://a.test/x' }\n<% end %>\n")

      expect(run('registry', 'import-feeds-yml', path)).to eq(1)
      expect(err.string).to include('ERB outside feed values; import feeds by hand')
    end

    context 'with feeds that cannot be imported' do
      let(:path) do
        source_file(<<~YAML)
          feeds:
            good:
              channel: { url: 'https://a.test/x' }
              selectors:
                items: { selector: li }
            my feed:
              channel: { url: 'https://b.test/y' }
              selectors:
                items: { selector: li }
            secret:
              channel: { url: 'https://c.test/z' }
              headers:
                Authorization: <%= ENV['SECRET'] %>
              selectors:
                items: { selector: li }
        YAML
      end

      it 'names both skipped feeds in the preview', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', path)).to eq(0)
        expect(out.string).to include('good -> a.test/x', 'my feed: SKIPPED', 'secret: SKIPPED', 'ERB')
      end

      it 'imports the rest and names what stays in feeds:', :aggregate_failures do
        expect(run('registry', 'import-feeds-yml', path, '--apply')).to eq(0)

        expect(Html2rss::Web::LocalFeeds.find('good')).not_to be_nil
        expect(Html2rss::Web::LocalFeeds.configs.keys).to eq(['a.test/x'])
        expect(out.string).to include('Skipped my feed, secret',
                                      'Remove the imported entries from feeds:; keep the skipped ones.')
        expect(out.string).not_to include('my feed -> ', 'secret -> ')
      end

      it 'never writes ERB source or evaluated secrets to disk', :aggregate_failures do
        ClimateControl.modify('SECRET' => 'hunter2') { run('registry', 'import-feeds-yml', path, '--apply') }

        written = Dir.glob(File.join(configs_dir, '**', '*')).select { File.file?(it) }.map { File.read(it) }.join
        expect(written).not_to include('hunter2', '<%')
      end

      it 'writes nothing and says so when every feed is skipped', :aggregate_failures do
        only_erb = source_file("feeds:\n  k:\n    channel: { url: '<%= 1 %>' }\n")

        expect(run('registry', 'import-feeds-yml', only_erb, '--apply')).to eq(0)
        expect(out.string).to include('Nothing to import')
        expect(File).not_to exist(configs_dir)
      end
    end
  end

  describe 'registry status output' do
    it 'keeps log lines off stdout', :aggregate_failures do
      place_feed('bad.yml', "registry:\n  id: bad.com/feed\nchannel: nope\n")

      run('registry', 'status')

      expect(out.string.lines).to all(match(/\A(Feeds directory|ok |invalid|\d+ served)/))
      expect(err.string).to include('feeds.local.invalid')
    end
  end

  it 'prints usage for unknown commands', :aggregate_failures do
    expect(run('nope')).to eq(1)
    expect(run('--help')).to eq(0)
  end
end
