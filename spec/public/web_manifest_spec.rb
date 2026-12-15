# frozen_string_literal: true

require 'json'
require 'spec_helper'

RSpec.describe 'public/manifest.webmanifest' do
  include Rack::Test::Methods

  def app = Html2rss::Web::App.freeze.app

  let(:manifest) do
    get '/manifest.webmanifest'
    JSON.parse(last_response.body)
  end
  let(:index_html) { File.read(File.expand_path('../../frontend/index.html', __dir__)) }

  def png_size(body) = body.byteslice(16, 8).unpack('NN')

  it 'serves the manifest as application/manifest+json' do
    get '/manifest.webmanifest'

    expect(last_response.status).to eq(200)
    expect(last_response.content_type).to start_with('application/manifest+json')
  end

  it 'is display-only with root-absolute identity and matching colours' do
    expect(manifest).to include('id' => '/', 'start_url' => '/', 'scope' => '/', 'display' => 'standalone',
                                'theme_color' => '#080808', 'background_color' => '#080808')
  end

  it 'accepts shares through a GET share target on the root' do
    expect(manifest['share_target']).to include('action' => '/', 'method' => 'GET')
  end

  it 'serves every icon with its declared type' do
    manifest['icons'].each do |icon|
      get icon['src']

      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to start_with(icon['type'])
    end
  end

  it 'declares 192, 512 and maskable icons whose PNG sizes match' do
    pngs = manifest['icons'].select { |icon| icon['type'] == 'image/png' }

    expect(pngs.map { |i| [i['sizes'], i['purpose']] }).to include(%w[192x192 any], %w[512x512 any],
                                                                   %w[512x512 maskable])
    pngs.each do |icon|
      get icon['src']
      expect(png_size(last_response.body)).to eq(icon['sizes'].split('x').map(&:to_i))
    end
  end

  it 'allows the manifest in the page CSP' do
    get '/'

    expect(last_response.headers['Content-Security-Policy']).to include("manifest-src 'self'")
  end

  it 'is linked from index.html with a matching theme-color' do
    expect(index_html).to include('<link rel="manifest" href="/manifest.webmanifest" />')
    expect(index_html[/<meta name="theme-color" content="([^"]+)"/, 1]).to eq(manifest['theme_color'])
  end
end
