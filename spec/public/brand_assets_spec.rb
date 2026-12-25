# frozen_string_literal: true

require 'digest'
require 'spec_helper'

RSpec.describe 'public/brand' do
  let(:brand_dir) { File.expand_path('../../public/brand', __dir__) }
  let(:manifest) { File.readlines(File.join(brand_dir, 'SHA256SUMS'), chomp: true).to_h { |line| line.split.reverse } }

  it 'lists every original in the checksum manifest' do
    expect(manifest.keys).to match_array(Dir.children(brand_dir) - %w[SHA256SUMS SOURCE.md])
  end

  it 'keeps public/feed.svg byte-identical to public/brand/mark.svg' do
    root = File.expand_path('../../public', __dir__)
    expect(File.binread("#{root}/feed.svg")).to eq(File.binread("#{root}/brand/mark.svg"))
  end

  originals = Dir.children(File.expand_path('../../public/brand', __dir__))
                 .grep_v(/\A\.|\ASHA256SUMS\z|\ASOURCE\.md\z/)
  originals.each do |name|
    it "matches SHA256SUMS: #{name}" do
      expect(Digest::SHA256.file(File.join(brand_dir, name)).hexdigest).to eq(manifest.fetch(name))
    end
  end
end
