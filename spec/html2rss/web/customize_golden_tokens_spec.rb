# frozen_string_literal: true

require 'spec_helper'

# Golden feed tokens minted once with a fixed secret and signed Customize claims (selectors with
# items.exclude/enhance/pagination, filters.exclude, auto_source.cleanup.keep_sponsored, channel
# language and time zone). Each must still decode, verify, re-validate against the pinned html2rss gem
# and expand to the recorded generator_input.
#
# A failure after a gem bump means tokens already in readers' hands would break: add a
# CustomizeSchema migration step. Do not re-mint or edit these fixtures to make the spec pass.
#
# EXCEPTION (CustomizeSchema version 2, one release): the stable-token rule is waived for version-1
# tokens that carry selectors. Two core changes in that release can change what a signed selector
# matches: the HTML5 parser (Nokogiri::HTML5, core #822) builds the tree a browser builds, and
# `attribute: datetime` selectors on <time> now parse strictly against the HTML date microsyntaxes.
# Those fixtures must be rejected with FeedRecreateRequiredError; version-1 tokens without selectors
# (the auto_* fixtures) keep rendering to their recorded generator input.
#
# `strategy_less_as_create_feed_issues` carries no `t`, like the tokens create_feed mints, so its
# strategy comes from the gem's Config.default_strategy_name (:auto in html2rss 0.37). A change in
# the gem's default strategy shows up here as well; decide whether issued feeds should follow it.
RSpec.describe 'Customized golden feed tokens' do
  fixtures = JSON.parse(File.read(File.expand_path('../../fixtures/customize_tokens.json', __dir__)))

  before do
    allow(Html2rss::Web::RuntimeEnv).to receive(:secret_key).and_return('golden-customize-fixture-secret')
    allow(Html2rss::Web::Flags).to receive_messages(auto_source_enabled?: true, customize_enabled?: true)
    allow(Html2rss::Web::AccountManager).to receive(:get_account_by_username)
      .with('alice').and_return({ username: 'alice', token: 'x', allowed_urls: ['*'] })
    allow(Html2rss::Web::LocalConfig).to receive(:global).and_return({})
  end

  it 'resolves strategy-less tokens through the pinned gem default' do
    expect(Html2rss::Config.default_strategy_name).to eq(:auto)
  end

  def resolve(token)
    Html2rss::Web::Feeds::SourceResolver.call(
      Html2rss::Web::Feeds::Contracts::Request.new(target_kind: :token, feed_name: nil, token:, params: {})
    )
  end

  fixtures.each do |fixture|
    if fixture.fetch('generator_input').key?('selectors')
      it "rejects #{fixture.fetch('name')} (version 1 with selectors) with a recreate-this-feed error" do
        expect { resolve(fixture.fetch('token')) }
          .to raise_error(Html2rss::Web::FeedRecreateRequiredError, /Recreate this feed/)
      end
    else
      it "renders #{fixture.fetch('name')} to its recorded generator input" do
        input = resolve(fixture.fetch('token')).generator_input

        expect(JSON.parse(JSON.generate(input))).to eq(fixture.fetch('generator_input'))
      end
    end
  end
end
