# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe Html2rss::Web::EnvironmentValidator do
  def stub_validation_logging
    allow(Html2rss::Web::Observability).to receive(:emit)
    allow(Kernel).to receive(:warn)
  end

  def expect_warned(*lines)
    lines.each { |line| expect(Kernel).to have_received(:warn).with(line) }
  end

  def expect_config_validation(component, details, level: :error)
    expect(Html2rss::Web::Observability).to have_received(:emit).with(
      event_name: 'config.validation',
      outcome: 'failure',
      details: { component:, details: },
      level:
    )
  end

  describe '.validate_environment!' do
    it 'keeps an existing secret key when validating the environment' do
      ClimateControl.modify('RACK_ENV' => 'development', 'HTML2RSS_SECRET_KEY' => 'keep-me') do
        described_class.validate_environment!
        expect(ENV.fetch('HTML2RSS_SECRET_KEY')).to eq('keep-me')
      end
    end

    it 'returns nil after setting the development key', :aggregate_failures do
      stub_validation_logging
      ClimateControl.modify('RACK_ENV' => 'development', 'HTML2RSS_SECRET_KEY' => nil) do
        result = :unset
        expect { result = described_class.validate_environment! }.not_to raise_error
        expect(result).to be_nil
      end
    end

    it 'sets a development default secret key without exiting' do
      stub_validation_logging

      ClimateControl.modify('RACK_ENV' => 'development', 'HTML2RSS_SECRET_KEY' => nil) do
        expect { described_class.validate_environment! }.not_to raise_error
        expect(ENV.fetch('HTML2RSS_SECRET_KEY')).to eq('development-default-key-not-for-production')
      end
    end

    it 'logs development default secret key warnings' do
      stub_validation_logging

      ClimateControl.modify('RACK_ENV' => 'development', 'HTML2RSS_SECRET_KEY' => nil) do
        expect { described_class.validate_environment! }.not_to raise_error
      end

      expect_config_validation('secret_key', 'Using development default secret key', level: :warn)
    end

    it 'logs missing production secret key failures before exiting' do
      stub_validation_logging

      ClimateControl.modify('RACK_ENV' => 'production', 'HTML2RSS_SECRET_KEY' => nil) do
        expect { described_class.validate_environment! }.to raise_error(SystemExit)
      end

      expect_config_validation('secret_key', 'Missing required secret key')
    end
  end

  describe '.validate_environment! (return and guidance)' do
    it 'prints each setup instruction line separately', :aggregate_failures do
      stub_validation_logging
      ClimateControl.modify('RACK_ENV' => 'production', 'HTML2RSS_SECRET_KEY' => nil) do
        expect { described_class.validate_environment! }.to raise_error(SystemExit)
      end

      expect(Kernel).to have_received(:warn).with('❌ ERROR: HTML2RSS_SECRET_KEY environment variable is not set!')
      expect(Kernel).to have_received(:warn).with('  1. Generate a secret key: openssl rand -hex 32')
    end
  end

  describe '.validate_production_security!' do
    it 'prints the full guidance for malformed account tokens', :aggregate_failures do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return([{ username: 'admin', token: nil }])

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect(Kernel).to have_received(:warn)
        .with('CRITICAL: Invalid account token configuration detected in production!')
      expect(Kernel).to have_received(:warn).with('Invalid token configuration found for users: admin')
    end

    it 'detects a create-feed placeholder among several accounts', :aggregate_failures do
      stub_validation_logging
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'ok', token: 'strong-account-token-012345' },
         { username: 'admin', token: 'CHANGE_ME_ADMIN_TOKEN' }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('account_tokens', 'Placeholder tokens for users: admin')
    end

    it 'prints the admin token remedy for the admin placeholder token' do
      stub_placeholder_account_with_auto_source
      stub_validation_logging

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end
      expect(Kernel).to have_received(:warn)
        .with('The admin account reads its token from HTML2RSS_ACCESS_TOKEN.')
    end

    it 'prints the remedy for a placeholder health-check token' do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'health-check', token: 'CHANGE_ME_HEALTH_CHECK_TOKEN' }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end
      expect(Kernel).to have_received(:warn)
        .with('Set a real token for the health-check account or remove the account from production config.')
    end

    it 'passes when auto source is on and no account token is a placeholder' do
      stub_validation_logging
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'ok', token: 'strong-account-token-012345' }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.not_to raise_error
      end
    end

    it 'accepts a String subclass token' do
      accounts = [{ username: 'a', token: Class.new(String).new('t' * 16) }]
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(accounts)
      stub_validation_logging

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.not_to raise_error
      end
    end

    it 'logs weak production secret keys before exiting' do
      stub_validation_logging

      ClimateControl.modify(
        'RACK_ENV' => 'production',
        'HTML2RSS_SECRET_KEY' => 'short-secret'
      ) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('secret_key', 'Invalid or weak secret key')
    end

    it 'fails boot when auto source is enabled with the placeholder create-feed token in production' do
      stub_validation_logging
      stub_placeholder_account_with_auto_source

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('account_tokens', 'Placeholder tokens for users: admin')
    end

    it 'fails boot when a scoped account keeps the placeholder create-feed token in production' do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'scoped-admin', token: 'CHANGE_ME_ADMIN_TOKEN', allowed_urls: ['https://example.com/*'] }]
      )
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('account_tokens', 'Placeholder tokens for users: scoped-admin')
    end

    it 'fails boot with a clear validation error when an account token is malformed' do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'admin', token: nil, allowed_urls: ['*'] }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('account_tokens', 'Invalid token configuration for users: admin')
    end

    it 'fails boot when the health-check account keeps the placeholder token in production' do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'health-check', token: 'CHANGE_ME_HEALTH_CHECK_TOKEN', allowed_urls: [] }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation(
        'health_check_token',
        'Placeholder health-check token is not allowed in production'
      )
    end

    it 'fails boot naming each account whose token is a placeholder, without printing the token', :aggregate_failures do
      stub_validation_logging
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(mixed_placeholder_accounts)

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.to raise_error(SystemExit)
      end

      expect_config_validation('account_tokens', 'Placeholder tokens for users: demo, ops')
      expect_warned('CRITICAL: Placeholder account tokens detected in production!',
                    'Set a real token or remove the account from production config. Affected users: demo, ops')
      expect(Kernel).not_to have_received(:warn).with(/CHANGE_ME/)
    end

    it 'allows production boot when the health-check account uses a non-placeholder token' do
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
        [{ username: 'health-check', token: 'strong-health-token-012345', allowed_urls: [] }]
      )

      ClimateControl.modify(production_env) do
        expect { described_class.validate_production_security! }.not_to raise_error
      end
    end
  end

  describe '.validate_environment! (details)' do
    it 'leaves an existing secret key untouched and silent', :aggregate_failures do
      stub_validation_logging
      ClimateControl.modify('RACK_ENV' => 'production', 'HTML2RSS_SECRET_KEY' => 'present') do
        expect(described_class.validate_environment!).to be_nil
        expect(ENV.fetch('HTML2RSS_SECRET_KEY')).to eq('present')
      end
      expect(Html2rss::Web::Observability).not_to have_received(:emit)
    end

    it 'warns on stderr about the development default', :aggregate_failures do
      stub_validation_logging
      ClimateControl.modify('RACK_ENV' => 'test', 'HTML2RSS_SECRET_KEY' => nil) do
        expect { described_class.validate_environment! }.not_to raise_error
      end

      expect(Kernel).to have_received(:warn).with('WARNING: Using default secret key for development/testing only!')
      expect(Kernel).to have_received(:warn).with('Set HTML2RSS_SECRET_KEY environment variable for production use.')
    end

    it 'prints setup instructions and exits with status 1 when the production key is missing', :aggregate_failures do
      stub_validation_logging
      status = nil
      ClimateControl.modify('RACK_ENV' => 'production', 'HTML2RSS_SECRET_KEY' => nil) do
        described_class.validate_environment!
      rescue SystemExit => error
        status = error.status
      end

      expect(status).to eq(1)
      expect(Kernel).to have_received(:warn).with(/HTML2RSS_SECRET_KEY environment variable is not set/)
      expect(Kernel).to have_received(:warn).with(/Generate a secret key: openssl rand -hex 32/)
    end
  end

  describe '.validate_production_security! (boundaries)' do
    def run_checked(accounts: [], auto_source: false, env: production_env)
      stub_validation_logging
      allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(accounts)
      allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(auto_source)
      status = nil
      ClimateControl.modify(env) do
        described_class.validate_production_security!
      rescue SystemExit => error
        status = error.status
      end
      status
    end

    it 'skips every check outside production', :aggregate_failures do
      %w[development test].each do |rack_env|
        status = run_checked(env: { 'RACK_ENV' => rack_env, 'HTML2RSS_SECRET_KEY' => 'x' })
        expect(status).to be_nil
      end
      expect(Html2rss::Web::AccountManager).not_to have_received(:accounts)
    end

    it 'accepts a secret key of exactly 32 characters and rejects 31', :aggregate_failures do
      expect(run_checked(env: production_env.merge('HTML2RSS_SECRET_KEY' => 'a' * 32))).to be_nil
      expect(run_checked(env: production_env.merge('HTML2RSS_SECRET_KEY' => 'a' * 31))).to eq(1)
    end

    it 'rejects the placeholder secret key even when long enough', :aggregate_failures do
      env = production_env.merge('HTML2RSS_SECRET_KEY' => 'your-generated-secret-key-here')

      expect(run_checked(env:)).to eq(1)
      expect_warned('CRITICAL: Invalid secret key for production deployment!',
                    'Secret key must be at least 32 characters and not the default placeholder.',
                    'Generate a secure key: openssl rand -hex 32')
    end

    it 'accepts tokens of exactly 16 characters and rejects 15', :aggregate_failures do
      expect(run_checked(accounts: [{ username: 'a', token: 't' * 16 }])).to be_nil
      expect(run_checked(accounts: [{ username: 'a', token: 't' * 15 }])).to eq(1)
    end

    it 'lists every weak-token user', :aggregate_failures do
      run_checked(accounts: [{ username: 'a', token: 'x' }, { username: 'b', token: 'y' },
                             { username: 'c', token: 'z' * 16 }])

      expect_config_validation('account_tokens', 'Weak tokens for users: a, b')
      expect(Kernel).to have_received(:warn).with('Weak tokens found for users: a, b')
      expect(Kernel).to have_received(:warn).with('All tokens must be at least 16 characters long.')
      expect(Kernel).to have_received(:warn).with('CRITICAL: Weak authentication tokens detected in production!')
    end

    it 'reports malformed tokens, using (unknown) for nameless accounts', :aggregate_failures do
      status = run_checked(accounts: [{ username: 'a', token: '' }, { token: 5 }, { username: 'ok', token: 't' * 16 }])

      expect(status).to eq(1)
      expect_config_validation('account_tokens', 'Invalid token configuration for users: a, (unknown)')
      expect(Kernel).to have_received(:warn).with('Each account token must be a non-empty string.')
    end

    it 'allows the placeholder create-feed token when auto source is disabled' do
      accounts = [{ username: 'admin', token: 'CHANGE_ME_ADMIN_TOKEN' }]

      expect(run_checked(accounts:, auto_source: false)).to be_nil
    end

    it 'prints the admin token hint when the admin shares failure with other placeholders' do
      accounts = [{ username: 'ci', token: 'CHANGE_ME_OTHER' }, { username: 'admin', token: 'CHANGE_ME_ADMIN_TOKEN' }]
      run_checked(accounts:, auto_source: true)

      expect(Kernel).to have_received(:warn).with('The admin account reads its token from HTML2RSS_ACCESS_TOKEN.')
    end

    it 'omits the admin token hint for other placeholder accounts', :aggregate_failures do
      status = run_checked(accounts: [{ username: 'ci', token: 'CHANGE_ME_OTHER' }], auto_source: true)

      expect(status).to eq(1)
      expect(Kernel).not_to have_received(:warn).with('The admin account reads its token from HTML2RSS_ACCESS_TOKEN.')
      expect(Kernel).not_to have_received(:warn).with(nil)
    end

    it 'ignores the health-check placeholder for other usernames' do
      accounts = [{ username: 'other', token: 'CHANGE_ME_HEALTH_CHECK_TOKEN' }]

      expect(run_checked(accounts:)).to be_nil
    end

    it 'ignores a non-placeholder token on the health-check account' do
      expect(run_checked(accounts: [{ username: 'health-check', token: 'real-token-0123456789' }])).to be_nil
    end

    it 'prints guidance for placeholder tokens', :aggregate_failures do
      run_checked(accounts: [{ username: 'admin', token: 'CHANGE_ME_ADMIN_TOKEN' }], auto_source: true)
      expect(Kernel).to have_received(:warn).with('CRITICAL: Placeholder account tokens detected in production!')
      expect(Kernel).to have_received(:warn).with('The admin account reads its token from HTML2RSS_ACCESS_TOKEN.')

      run_checked(accounts: [{ username: 'health-check', token: 'CHANGE_ME_HEALTH_CHECK_TOKEN' }])
      expect(Kernel).to have_received(:warn).with('CRITICAL: Placeholder health-check token detected in production!')
    end
  end

  # @return [Array<Hash{Symbol=>Object}>]
  def mixed_placeholder_accounts
    [{ username: 'demo', token: 'CHANGE_ME_DEMO_TOKEN', allowed_urls: [] },
     { username: 'ops', token: 'CHANGE_ME_anything-else-long', allowed_urls: [] },
     { username: 'ok', token: 'strong-account-token-012345', allowed_urls: [] }]
  end

  # @return [Hash{String=>String}]
  def production_env
    {
      'RACK_ENV' => 'production',
      'HTML2RSS_SECRET_KEY' => 'a' * 32
    }
  end

  # @return [void]
  def stub_placeholder_account_with_auto_source
    allow(Html2rss::Web::AccountManager).to receive(:accounts).and_return(
      [{ username: 'admin', token: 'CHANGE_ME_ADMIN_TOKEN', allowed_urls: ['*'] }]
    )
    allow(Html2rss::Web::Flags).to receive(:auto_source_enabled?).and_return(true)
  end
end
