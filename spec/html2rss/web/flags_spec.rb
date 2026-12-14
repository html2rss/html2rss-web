# frozen_string_literal: true

require 'spec_helper'
require 'climate_control'

RSpec.describe Html2rss::Web::Flags do
  describe '.customize_enabled?' do
    it 'defaults on in development and off in production', :aggregate_failures do
      ClimateControl.modify('RACK_ENV' => 'development', 'CUSTOMIZE_ENABLED' => nil) do
        expect(described_class.customize_enabled?).to be(true)
      end
      ClimateControl.modify('RACK_ENV' => 'production', 'CUSTOMIZE_ENABLED' => nil) do
        expect(described_class.customize_enabled?).to be(false)
      end
    end

    it 'is overridden by CUSTOMIZE_ENABLED' do
      ClimateControl.modify('RACK_ENV' => 'production', 'CUSTOMIZE_ENABLED' => 'true') do
        expect(described_class.customize_enabled?).to be(true)
      end
    end
  end

  describe '.auto_source_enabled?' do
    it 'defaults to true in development when unset' do
      ClimateControl.modify('RACK_ENV' => 'development', 'AUTO_SOURCE_ENABLED' => nil) do
        expect(described_class.auto_source_enabled?).to be(true)
      end
    end

    it 'defaults to false when RACK_ENV itself is unset' do
      ClimateControl.modify('RACK_ENV' => nil, 'AUTO_SOURCE_ENABLED' => nil) do
        expect(described_class.auto_source_enabled?).to be(false)
      end
    end

    it 'defaults to false in production when unset' do
      ClimateControl.modify('RACK_ENV' => 'production', 'AUTO_SOURCE_ENABLED' => nil) do
        expect(described_class.auto_source_enabled?).to be(false)
      end
    end
  end

  describe '.feeds_cache_max_size' do
    it 'defaults to 500 when unset' do
      ClimateControl.modify('FEEDS_CACHE_MAX_SIZE' => nil) do
        expect(described_class.feeds_cache_max_size).to eq(500)
      end
    end

    it 'returns the configured integer' do
      ClimateControl.modify('FEEDS_CACHE_MAX_SIZE' => '100') do
        expect(described_class.feeds_cache_max_size).to eq(100)
      end
    end
  end

  describe '.validate!' do
    it 'coerces non-true boolean values to false without raising' do
      ClimateControl.modify('AUTO_SOURCE_ENABLED' => 'not-a-bool') do
        expect { described_class.validate! }.not_to raise_error
        expect(described_class.auto_source_enabled?).to be(false)
      end
    end

    it 'raises for unknown managed feature keys' do
      ClimateControl.modify('AUTO_SOURCE_ENABLED_EXTRA' => 'true') do
        expect do
          described_class.validate!
        end.to raise_error(ArgumentError, 'Unknown feature flags: AUTO_SOURCE_ENABLED_EXTRA')
      end
    end

    it 'fails loudly on the retired REFINE_ENABLED instead of ignoring it' do
      ClimateControl.modify('REFINE_ENABLED' => 'true') do
        expect { described_class.validate! }.to raise_error(ArgumentError, 'Unknown feature flags: REFINE_ENABLED')
      end
    end

    it 'lists several unknown keys sorted' do
      ClimateControl.modify('RATE_LIMIT_ZED' => '1', 'RATE_LIMIT_ALPHA' => '1') do
        expect { described_class.validate! }
          .to raise_error(ArgumentError, 'Unknown feature flags: RATE_LIMIT_ALPHA, RATE_LIMIT_ZED')
      end
    end

    it 'returns nil when all flags are valid' do
      expect(described_class.validate!).to be_nil
    end

    it 'names the env key and value for a failed constraint' do
      ClimateControl.modify('FEEDS_CACHE_MAX_SIZE' => '0') do
        expect { described_class.validate! }
          .to raise_error(ArgumentError, "Malformed flag 'FEEDS_CACHE_MAX_SIZE': value '0' failed constraints")
      end
    end

    it 'rejects non-decimal integers' do
      ClimateControl.modify('FEEDS_CACHE_MAX_SIZE' => '0x10') do
        expect { described_class.validate! }
          .to raise_error(ArgumentError, "Malformed flag 'FEEDS_CACHE_MAX_SIZE': expected integer, got '0x10'")
      end
    end

    it 'raises for invalid feeds cache max size' do
      ClimateControl.modify('FEEDS_CACHE_MAX_SIZE' => '0') do
        expect { described_class.validate! }.to raise_error(ArgumentError, /failed constraints/)
      end
    end
  end

  describe '.reader' do
    after do
      %i[probe_flag? probe_count].each do |name|
        described_class.singleton_class.send(:remove_method, name) if described_class.respond_to?(name)
      end
    end

    it 'defines a ?-suffixed reader for boolean flags and a plain one otherwise', :aggregate_failures do
      described_class.send(:reader, :probe_flag,
                           described_class::Definition.new(env_key: 'X', type: :boolean, default: -> { true }))
      described_class.send(:reader, :probe_count,
                           described_class::Definition.new(env_key: 'X', type: :integer, default: -> { 3 }))

      expect(described_class.probe_flag?).to be(true)
      expect(described_class.probe_count).to eq(3)
      expect(described_class).not_to respond_to(:probe_flag, :probe_count?)
    end
  end

  describe 'boolean coercion' do
    it 'ignores case and surrounding whitespace' do
      ClimateControl.modify('AUTO_SOURCE_ENABLED' => ' TRUE ') do
        expect(described_class.auto_source_enabled?).to be(true)
      end
    end

    it 'treats only "true" as true', :aggregate_failures do
      ClimateControl.modify('AUTO_SOURCE_ENABLED' => 'true') do
        expect(described_class.auto_source_enabled?).to be(true)
      end
    end

    it 'treats false, 1, 0, yes, and blank as false', :aggregate_failures do
      %w[false 1 0 yes].each do |raw|
        ClimateControl.modify('AUTO_SOURCE_ENABLED' => raw) do
          expect(described_class.auto_source_enabled?).to be(false), "expected #{raw.inspect} → false"
        end
      end

      ClimateControl.modify('RACK_ENV' => 'production', 'AUTO_SOURCE_ENABLED' => '') do
        expect(described_class.auto_source_enabled?).to be(false)
      end
    end
  end
end
