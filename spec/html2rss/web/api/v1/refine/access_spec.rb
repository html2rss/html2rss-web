# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Api::V1::Refine::Access do
  let(:account) { { username: 'alice', allowed_urls: ['*'] } }
  let(:request) { refine_request({}) }

  describe '.ensure_allowed!' do
    before do
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(account)
      allow(Html2rss::Web::Flags).to receive_messages(refine_enabled?: true, auto_source_enabled?: true)
    end

    it 'returns the account authenticated from the request', :aggregate_failures do
      expect(described_class.ensure_allowed!(request)).to eq(account)
      expect(Html2rss::Web::Auth).to have_received(:authenticate).with(request)
    end

    it 'authenticates before revealing that the refine is disabled', :aggregate_failures do
      allow(Html2rss::Web::Flags).to receive(:refine_enabled?).and_return(false)
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(nil)

      expect { described_class.ensure_allowed!(request) }
        .to raise_error(Html2rss::Web::UnauthorizedError, 'Authentication required')
    end

    it 'forbids a disabled refine' do
      allow(Html2rss::Web::Flags).to receive(:refine_enabled?).and_return(false)

      expect { described_class.ensure_allowed!(request) }
        .to raise_error(Html2rss::Web::ForbiddenError, 'Refine is disabled')
    end

    it 'requires auto-source only for live fetches', :aggregate_failures do
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(false)

      expect(described_class.ensure_allowed!(request)).to eq(account)
      expect { described_class.ensure_live_fetch_allowed!(request) }
        .to raise_error(Html2rss::Web::AutoSourceDisabledError)
    end

    it 'returns the account for a live fetch when auto-source is enabled', :aggregate_failures do
      expect(described_class.ensure_live_fetch_allowed!(request)).to eq(account)
      expect(Html2rss::Web::Auth).to have_received(:authenticate).with(request)
    end

    it 'authenticates a live fetch before revealing that auto-source is disabled' do
      allow(Html2rss::Web::Auth).to receive(:authenticate).and_return(nil)
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(false)

      expect { described_class.ensure_live_fetch_allowed!(request) }.to raise_error(Html2rss::Web::UnauthorizedError)
    end
  end
end
