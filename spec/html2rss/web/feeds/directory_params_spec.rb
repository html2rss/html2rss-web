# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::Feeds::DirectoryParams do
  it 'matches when params equal defaults', :aggregate_failures do
    expect(described_class.match?({ 'id' => 'b006wkfp' }, { 'id' => 'b006wkfp' })).to be(true)
    expect(described_class.match?({}, {})).to be(true)
  end

  it 'matches when request omits keys that have defaults' do
    expect(described_class.match?({ id: 'b006wkfp' }, {})).to be(true)
  end

  it 'rejects extra or non-default values', :aggregate_failures do
    expect(described_class.match?({ 'id' => 'b006wkfp' }, { 'id' => 'other' })).to be(false)
    expect(described_class.match?({}, { 'page' => '2' })).to be(false)
  end

  it 'treats symbol and string keys and non-string values alike', :aggregate_failures do
    expect(described_class.match?({ id: 'a', page: 2 }, { 'id' => 'a', 'page' => '2' })).to be(true)
    expect(described_class.match?({ 'id' => 'a' }, { id: 'a' })).to be(true)
    expect(described_class.match?({ id: 'a' }, { id: :a })).to be(true)
  end

  it 'treats nil as the empty string', :aggregate_failures do
    expect(described_class.match?({ a: nil }, { 'a' => '' })).to be(true)
    expect(described_class.match?({ a: '' }, { a: nil })).to be(true)
    expect(described_class.match?({ a: nil }, { a: 'x' })).to be(false)
    expect(described_class.match?({ a: 'x' }, { a: nil })).to be(false)
  end

  it 'rejects keys without a default even when blank', :aggregate_failures do
    expect(described_class.match?({}, { 'x' => nil })).to be(false)
    expect(described_class.match?({ a: '1' }, { a: '1', b: '' })).to be(false)
  end

  it 'accepts nil bags as empty', :aggregate_failures do
    expect(described_class.match?(nil, nil)).to be(true)
    expect(described_class.match?({ a: '1' }, nil)).to be(true)
    expect(described_class.match?(nil, { a: '1' })).to be(false)
  end

  it 'compares each key against its own default', :aggregate_failures do
    defaults = { a: '1', b: '2' }

    expect(described_class.match?(defaults, { a: '1', b: '2' })).to be(true)
    expect(described_class.match?(defaults, { a: '2' })).to be(false)
    expect(described_class.match?(defaults, { b: '1' })).to be(false)
  end
end
