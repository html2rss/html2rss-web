# frozen_string_literal: true

require 'spec_helper'
require 'rack/mock'

RSpec.describe Html2rss::Web::RequestContextMiddleware do
  it 'classifies the closed route groups', :aggregate_failures do
    app = middleware_app
    request = Rack::MockRequest.new(app)

    route_group_rows.each do |http_method, path, group|
      response = request.request(http_method, path)
      expect(response.body).to eq("#{group}:#{http_method}"), "expected #{http_method} #{path}"
    end
  end

  it 'sets response request id header' do
    response = Rack::MockRequest.new(middleware_app).get('/api/v1/health')
    expect(response['X-Request-Id']).not_to be_empty
  end

  it 'redacts feed tokens from request context paths' do
    response = Rack::MockRequest.new(redaction_app).get('/api/v1/feeds/sensitive-token-value.json')
    expect(response.body).to eq('/api/v1/feeds/[REDACTED].json')
  end

  describe 'request context' do
    let(:now) { Time.new(2026, 1, 2, 5, 4, 5, '+02:00') }
    let(:seen) { [] }
    let(:app) do
      lambda do |env|
        seen << { context: Html2rss::Web::RequestContext.current, env: env }
        [201, { 'X-App' => 'yes' }, ['body']]
      end
    end

    def context = seen.last[:context]

    before do
      allow(Time).to receive(:now).and_return(now)
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(42.5)
    end

    it 'builds the context from the request', :aggregate_failures do
      Rack::MockRequest.new(described_class.new(app)).get('/api/v1/health?strategy=botasaurus')

      expect(context).to have_attributes(
        path: '/api/v1/health', http_method: 'GET', route_group: 'health', actor: nil,
        strategy: 'botasaurus', started_at: '2026-01-02T03:04:05Z', monotonic_start: 42.5
      )
    end

    it 'bounds the strategy and drops a non-string one', :aggregate_failures do
      mock = Rack::MockRequest.new(described_class.new(app))

      mock.get("/?strategy=#{'s' * 5_000}")
      expect(context.strategy).to end_with('...[truncated]')

      mock.get('/?strategy[]=a&strategy[]=b')
      expect(context.strategy).to be_nil

      mock.get('/?strategy[a]=b')
      expect(context.strategy).to be_nil
    end

    it 'bounds the request id and returns the same value that is logged', :aggregate_failures do
      response = Rack::MockRequest.new(described_class.new(app)).get('/', 'HTTP_X_REQUEST_ID' => 'r' * 5_000)

      expect(context.request_id).to end_with('...[truncated]')
      expect(response['X-Request-Id']).to eq(context.request_id)
    end

    it 'keeps printable characters only in the request id', :aggregate_failures do
      mock = Rack::MockRequest.new(described_class.new(app))

      response = mock.get('/', 'HTTP_X_REQUEST_ID' => "ab\r\ncd\te\x00f")
      expect(context.request_id).to eq('abcdef')
      expect(response['X-Request-Id']).to eq('abcdef')

      response = mock.get('/', 'HTTP_X_REQUEST_ID' => "\r\n\t")
      expect(context.request_id).to match(/\A\h{16}\z/)
      expect(response['X-Request-Id']).to eq(context.request_id)
    end

    it 'survives a path with invalid bytes', :aggregate_failures do
      response = Rack::MockRequest.new(described_class.new(app)).get('/', 'PATH_INFO' => "/\xFF\xFEab".b)

      expect(response.status).to eq(201)
      expect(context.path).to eq('/??ab')
    end

    it 'leaves the strategy empty when none is requested' do
      Rack::MockRequest.new(described_class.new(app)).get('/')

      expect(context.strategy).to be_nil
    end

    it 'leaves a form body unread for the app', :aggregate_failures do
      body = instance_double(StringIO)
      allow(body).to receive(:read).and_raise(EOFError)
      env = Rack::MockRequest.env_for('/?strategy=botasaurus', method: 'POST')
      env.update('rack.input' => body, 'CONTENT_TYPE' => 'application/x-www-form-urlencoded')

      expect(described_class.new(app).call(env).first).to eq(201)
      expect(context.strategy).to eq('botasaurus')
    end

    ['a=%', 'a=1&a[b]=2', "a#{'[b]' * 200}=1"].each do |query|
      it "serves the malformed query #{query[0, 12]} without a strategy", :aggregate_failures do
        env = Rack::MockRequest.env_for('/').merge('QUERY_STRING' => query)

        expect(described_class.new(app).call(env).first).to eq(201)
        expect(context.strategy).to be_nil
      end
    end

    it 'upcases the request method', :aggregate_failures do
      described_class.new(app).call(Rack::MockRequest.env_for('/', 'REQUEST_METHOD' => 'get'))

      expect(context.http_method).to eq('GET')
    end

    it 'tolerates environments without a request method or path', :aggregate_failures do
      described_class.new(app).call({})

      expect(context).to have_attributes(http_method: '', path: '', route_group: 'static')
    end

    it 'exposes the context to the app through the Rack env and the fiber', :aggregate_failures do
      Rack::MockRequest.new(described_class.new(app)).get('/')

      expect(seen.last[:env]['html2rss.request_context']).to equal(context)
      expect(context).to be_a(Html2rss::Web::RequestContext::Context)
    end

    it 'clears the fiber context after the request', :aggregate_failures do
      Rack::MockRequest.new(described_class.new(app)).get('/')

      expect(Html2rss::Web::RequestContext.current).to be_nil
    end

    it 'clears the fiber context when the app raises', :aggregate_failures do
      failing = ->(_env) { raise 'boom' }

      expect { described_class.new(failing).call(Rack::MockRequest.env_for('/')) }.to raise_error('boom')
      expect(Html2rss::Web::RequestContext.current).to be_nil
    end

    it 'passes status, headers and body through the app', :aggregate_failures do
      response = Rack::MockRequest.new(described_class.new(app)).get('/')

      expect(response.status).to eq(201)
      expect(response['X-App']).to eq('yes')
      expect(response.body).to eq('body')
    end

    it 'hands the app the original env' do
      env = Rack::MockRequest.env_for('/marker')
      described_class.new(app).call(env)

      expect(seen.last[:env]).to equal(env)
    end
  end

  describe 'request ids' do
    let(:app) { ->(_env) { [200, {}, [Html2rss::Web::RequestContext.current.request_id]] } }

    def get(headers = {}) = Rack::MockRequest.new(described_class.new(app)).get('/', headers)

    it 'echoes an incoming id into the context and the response header', :aggregate_failures do
      response = get('HTTP_X_REQUEST_ID' => 'abc-123')

      expect(response.body).to eq('abc-123')
      expect(response['X-Request-Id']).to eq('abc-123')
    end

    it 'strips whitespace around an incoming id', :aggregate_failures do
      response = get('HTTP_X_REQUEST_ID' => "  abc-123 \t")

      expect(response.body).to eq('abc-123')
      expect(response['X-Request-Id']).to eq('abc-123')
    end

    it 'generates a 16-character hex id when the header is absent', :aggregate_failures do
      response = get

      expect(response.body).to match(/\A\h{16}\z/)
      expect(response['X-Request-Id']).to eq(response.body)
    end

    it 'generates an id when the header is blank', :aggregate_failures do
      response = get('HTTP_X_REQUEST_ID' => '   ')

      expect(response.body).to match(/\A\h{16}\z/)
    end

    it 'does not override a request id header set by the app' do
      app = ->(_env) { [200, { 'X-Request-Id' => 'from-app' }, []] }
      response = Rack::MockRequest.new(described_class.new(app)).get('/', 'HTTP_X_REQUEST_ID' => 'incoming')

      expect(response['X-Request-Id']).to eq('from-app')
    end
  end

  private

  # @return [Array<Array<(String, String, String)>>]
  def route_group_rows # rubocop:disable Metrics/MethodLength
    [
      ['GET', '/api/v1/health', 'health'],
      ['GET', '/api/v1/health/ready', 'health'],
      ['GET', '/api/v1/configs', 'catalog'],
      ['POST', '/api/v1/feeds', 'feed_create'],
      *Html2rss::Web::Routes::ApiV1::FeedRoutes::CUSTOMIZE_HANDLERS.keys.flat_map do |action|
        [['POST', "/api/v1/feeds/#{action}", 'customize'], ['GET', "/api/v1/feeds/#{action}", 'static']]
      end,
      ['GET', '/api/v1/feeds/sensitive-token-value.json', 'feed_render'],
      ['GET', '/apple.com/newsroom.rss', 'feed_render'],
      ['GET', '/feeds/example', 'feed_render'],
      ['GET', '/', 'static'],
      ['GET', '/assets/app.js', 'static'],
      ['GET', '/api/v1/nope', 'static']
    ]
  end

  # @return [Html2rss::Web::RequestContextMiddleware]
  def middleware_app
    app = lambda do |_env|
      context = Html2rss::Web::RequestContext.current
      [200, { 'Content-Type' => 'text/plain' }, ["#{context.route_group}:#{context.http_method}"]]
    end
    described_class.new(app)
  end

  # @return [Html2rss::Web::RequestContextMiddleware]
  def redaction_app
    app = lambda do |_env|
      context = Html2rss::Web::RequestContext.current
      [200, { 'Content-Type' => 'text/plain' }, [context.path]]
    end
    described_class.new(app)
  end
end
