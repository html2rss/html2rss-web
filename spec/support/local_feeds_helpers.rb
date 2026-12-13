# frozen_string_literal: true

require 'climate_control'
require 'tmpdir'

# Points HTML2RSS_FEEDS_DIR at an empty temp directory and offers feed fixtures.
RSpec.shared_context 'with a local feeds directory' do
  let(:feeds_dir) { Dir.mktmpdir('feeds') }
  let(:configs_dir) { File.join(feeds_dir, 'configs') }

  # Scan on every access unless an example tests the throttle itself.
  before { stub_const('Html2rss::Web::LocalFeeds::CHECK_INTERVAL', 0) }

  around do |example|
    ClimateControl.modify('HTML2RSS_FEEDS_DIR' => feeds_dir) do
      Html2rss::Web::LocalFeeds.reload!
      example.run
    ensure
      FileUtils.rm_rf(feeds_dir)
      Html2rss::Web::LocalFeeds.reload!
    end
  end

  def feed_yaml(id: 'example.com/news', title: 'Example News', **extra)
    registry = id ? { registry: { id: }.merge(extra.delete(:registry) || {}) } : {}
    {
      channel: { url: 'https://example.com/news', title: },
      selectors: { items: { selector: 'li' }, title: { selector: 'a' } }
    }.merge(registry, extra).then { JSON.parse(it.to_json).to_yaml }
  end

  def place_feed(name, yaml = feed_yaml)
    path = File.join(configs_dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, yaml)
    path
  end
end
