# frozen_string_literal: true

require 'spec_helper'

# Golden feed tokens minted once with a fixed secret and signed Refine claims (selectors with
# items.exclude/enhance/pagination, filters.exclude, auto_source.cleanup.keep_sponsored, channel
# language and time zone). Each must still decode, verify, re-validate against the pinned html2rss gem
# and expand to the recorded generator_input.
#
# A failure after a gem bump means tokens already in readers' hands would break: add a
# RefineSchema migration step. Do not re-mint or edit these fixtures to make the spec pass.
RSpec.describe 'Refined golden feed tokens' do
  fixtures = JSON.parse(File.read(File.expand_path('../../fixtures/refine_tokens.json', __dir__)))

  before do
    allow(Html2rss::Web::RuntimeEnv).to receive(:secret_key).and_return('golden-refine-fixture-secret')
    allow(Html2rss::Web::Flags).to receive_messages(auto_source_enabled?: true, refine_enabled?: true)
    allow(Html2rss::Web::AccountManager).to receive(:get_account_by_username)
      .with('alice').and_return({ username: 'alice', token: 'x', allowed_urls: ['*'] })
    allow(Html2rss::Web::LocalConfig).to receive(:global).and_return({})
  end

  fixtures.each do |fixture|
    it "renders #{fixture.fetch('name')} to its recorded generator input" do
      request = Html2rss::Web::Feeds::Contracts::Request.new(
        target_kind: :token, feed_name: nil, token: fixture.fetch('token'), params: {}
      )
      input = Html2rss::Web::Feeds::SourceResolver.call(request).generator_input

      expect(JSON.parse(JSON.generate(input))).to eq(fixture.fetch('generator_input'))
    end
  end
end
