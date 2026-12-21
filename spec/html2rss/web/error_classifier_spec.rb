# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::ErrorClassifier do
  describe '.classify' do
    def with_cause(outer, cause)
      raise outer, cause: cause
    rescue StandardError => error
      error
    end

    it 'finds special gem errors anywhere in the cause chain', :aggregate_failures do
      {
        Html2rss::RequestService::BlockedSurfaceDetected => described_class::Decisions::BLOCKED_SURFACE,
        Html2rss::RequestService::BotasaurusConnectionFailed => described_class::Decisions::SCRAPER_UNAVAILABLE,
        Html2rss::RequestService::PrivateNetworkDenied => described_class::Decisions::PRIVATE_NETWORK_DENIED
      }.each do |klass, decision|
        wrapped = with_cause(StandardError.new('wrapper'), klass.new('inner'))

        expect(described_class.classify(wrapped)).to eq(decision)
      end
    end

    it 'classifies a wrapped NoItemsError and a wrapped timeout from the chain', :aggregate_failures do
      empty = Html2rss::NoItemsError.new(attempts: [], surface_category: :app_shell)
      timed_out = Html2rss::RequestService::RequestTimedOut.new('t', timeout_phase: 'queue')

      expect(described_class.classify(with_cause(StandardError.new('w'), empty)))
        .to eq(described_class::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
      expect(described_class.classify(with_cause(StandardError.new('w'), timed_out)))
        .to eq(described_class::Decisions::SERVICE_UNAVAILABLE)
    end

    it 'marks shell surfaces uncacheable and other empty surfaces cacheable', :aggregate_failures do
      %i[app_shell high_entropy_surface].each do |category|
        error = Html2rss::NoItemsError.new(attempts: [], surface_category: category)
        expect(described_class.classify(error)).to eq(described_class::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
      end
      other = Html2rss::NoItemsError.new(attempts: [], surface_category: :listing)
      expect(described_class.classify(other)).to eq(described_class::Decisions::EXTRACTION_EMPTY)
    end

    it 'reports a request Rack cannot parse as a client error', :aggregate_failures do
      decision = described_class.classify(Rack::QueryParser::InvalidParameterError.new('invalid %-encoding'))

      expect(decision).to eq(described_class::Decisions::MALFORMED_REQUEST)
      expect(decision).to have_attributes(status: 400, code: 'BAD_REQUEST', kind: 'input', retryable: false)
    end

    it 'reports generic HttpErrors as server failures' do
      expect(described_class.classify(Html2rss::Web::HttpError.new).kind).to eq('server')
    end

    it 'carries core schema issues on a 400 and none on a plain bad request', :aggregate_failures do
      report = Html2rss::Config.validate({ auto_source: {},
                                           channel: { url: 'https://example.com/', language: 'xx_invalid' } })
      decision = described_class.classify(Html2rss::Web::SchemaInvalidError.new(report))

      expect(decision).to have_attributes(status: 400, code: 'BAD_REQUEST', message: report.to_s)
      expect(decision.issues).to eq([{ path: %w[channel language], message: 'is in invalid format' }])
      expect(described_class.classify(Html2rss::Web::BadRequestError.new('nope')).issues).to be_nil
    end

    it 'classifies a feed that must be recreated as a visible, non-retryable 422', :aggregate_failures do
      decision = described_class.classify(Html2rss::Web::FeedRecreateRequiredError.new)

      expect(decision).to have_attributes(status: 422, code: 'FEED_RECREATE_REQUIRED', kind: 'input',
                                          retryable: false, next_action: 'correct_input')
      expect(decision.message).to include('Recreate this feed')
    end

    it 'walks the cause chain once per distinct exception, even for equal-looking exceptions', :aggregate_failures do
      inner = StandardError.new('same')
      outer = with_cause(StandardError.new('same'), inner)

      expect(described_class.error_chain(outer)).to eq([outer, inner])
      expect(described_class.error_chain(nil)).to eq([])
    end

    it 'stops walking at a cause cycle' do
      first = StandardError.new('a')
      second = with_cause(StandardError.new('b'), first)
      first.define_singleton_method(:cause) { second }

      expect(described_class.error_chain(first)).to eq([first, second])
    end

    it 'returns a carried Decision without remapping' do
      decided = described_class::DecidedError.new(described_class::Decisions::BLOCKED_SURFACE)

      expect(described_class.classify(decided)).to eq(described_class::Decisions::BLOCKED_SURFACE)
    end

    it 'carries diagnostics on DecidedError', :aggregate_failures do
      diagnostics = described_class::Diagnostics.from_attempts(
        [{ strategy: :default, items_count: 0, error_class: nil }]
      )
      decided = described_class::DecidedError.new(described_class::Decisions::BLOCKED_SURFACE, diagnostics:)

      expect(decided.diagnostics).to eq(diagnostics)
      expect(described_class::Diagnostics.from_error(decided)).to eq(diagnostics)
    end

    it 'returns the extraction-empty decision for NoItemsError' do
      expect(described_class.classify(Html2rss::NoItemsError.new(attempts: []))).to eq(
        described_class::Decisions::EXTRACTION_EMPTY
      )
    end

    it 'keeps listing NoItemsError cacheable EXTRACTION_EMPTY' do
      error = Html2rss::NoItemsError.new(attempts: [], surface_category: :listing)

      expect(described_class.classify(error)).to eq(described_class::Decisions::EXTRACTION_EMPTY)
    end

    it 'maps blocked_surface NoItemsError to BLOCKED_SURFACE' do
      error = Html2rss::NoItemsError.new(attempts: [], surface_category: :blocked_surface)

      expect(described_class.classify(error)).to eq(described_class::Decisions::BLOCKED_SURFACE)
    end

    it 'maps app_shell NoItemsError to uncacheable EXTRACTION_EMPTY' do
      error = Html2rss::NoItemsError.new(attempts: [], surface_category: :app_shell)

      expect(described_class.classify(error)).to eq(described_class::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
    end

    it 'maps high_entropy_surface NoItemsError to uncacheable EXTRACTION_EMPTY' do
      error = Html2rss::NoItemsError.new(attempts: [], surface_category: :high_entropy_surface)

      expect(described_class.classify(error)).to eq(described_class::Decisions::EXTRACTION_EMPTY_UNCACHEABLE)
    end

    it 'detects NoItemsError through Exception#cause' do
      root = Html2rss::NoItemsError.new(attempts: [])
      wrapped = StandardError.new('wrapped')
      outer = StandardError.new('outer')
      allow(outer).to receive(:cause).and_return(wrapped)
      allow(wrapped).to receive(:cause).and_return(root)

      expect(described_class.classify(outer)).to eq(described_class::Decisions::EXTRACTION_EMPTY)
    end

    it 'ignores attempts payload when mapping HTTP semantics' do
      error = Html2rss::NoItemsError.new(attempts: [{ strategy: :default, items_count: 0 }])

      expect(described_class.classify(error)).to have_attributes(
        status: 422,
        code: 'EXTRACTION_EMPTY',
        kind: 'input',
        cacheable: true,
        retryable: false,
        next_action: 'correct_input',
        retry_action: 'none',
        message: a_string_including('could not extract feed items')
      )
    end

    it 'returns the blocked-surface decision for BlockedSurfaceDetected' do
      error = Html2rss::RequestService::BlockedSurfaceDetected.new('challenge')

      expect(described_class.classify(error)).to eq(described_class::Decisions::BLOCKED_SURFACE)
    end

    it 'exposes blocked-surface cache policy and empty reason', :aggregate_failures do
      expect(described_class::Decisions::BLOCKED_SURFACE.cacheable).to be(true)
      expect(described_class::Decisions::BLOCKED_SURFACE.empty_reason).to eq('blocked_surface')
    end

    it 'classifies a target ConnectionFailed as an unreachable upstream', :aggregate_failures do
      expect(described_class.classify(Html2rss::RequestService::ConnectionFailed.new('refused'))).to eq(
        described_class::Decisions::UPSTREAM_UNREACHABLE
      )
      expect(described_class::Decisions::UPSTREAM_UNREACHABLE).to have_attributes(
        status: 502, kind: 'network', retryable: true, cacheable: false
      )
    end

    it 'uses one human sentence for classified user decisions', :aggregate_failures do
      expect(described_class::Decisions::BLOCKED_SURFACE.message).to eq(
        'This site blocked automated access. Try another URL or site.'
      )
      expect(described_class::Decisions::SCRAPER_UNAVAILABLE.message).to eq('Feed fetching is temporarily unavailable.')
      expect(described_class::Decisions::SERVICE_UNAVAILABLE.message).to eq(
        'The server is too busy or the request timed out.'
      )
      expect(described_class::Decisions::GATEWAY_TIMEOUT.message).to eq('The target website took too long to respond.')
    end

    it 'returns the scraper-unavailable decision for BotasaurusConnectionFailed' do
      error = Html2rss::RequestService::BotasaurusConnectionFailed.new('connection refused')

      expect(described_class.classify(error)).to eq(described_class::Decisions::SCRAPER_UNAVAILABLE)
    end

    it 'returns gateway timeout for RequestTimedOut (Botasaurus/HTTPX wall-clock)' do
      error = Html2rss::RequestService::RequestTimedOut.new('Botasaurus scrape timed out')

      expect(described_class.classify(error)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'returns gateway timeout for RequestTimedOut with timeout_phase work' do
      error = Html2rss::RequestService::RequestTimedOut.new('work timed out', timeout_phase: 'work')

      expect(described_class.classify(error)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'returns service unavailable for RequestTimedOut with timeout_phase queue' do
      error = Html2rss::RequestService::RequestTimedOut.new('queued too long', timeout_phase: 'queue')

      expect(described_class.classify(error)).to eq(described_class::Decisions::SERVICE_UNAVAILABLE)
    end

    it 'returns service unavailable for RequestTimedOut with timeout_phase boot' do
      error = Html2rss::RequestService::RequestTimedOut.new('browser boot timed out', timeout_phase: 'boot')

      expect(described_class.classify(error)).to eq(described_class::Decisions::SERVICE_UNAVAILABLE)
    end

    it 'detects RequestTimedOut through Exception#cause' do
      root = Html2rss::RequestService::RequestTimedOut.new('timed out')
      wrapped = StandardError.new('wrapped')
      allow(wrapped).to receive(:cause).and_return(root)

      expect(described_class.classify(wrapped)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'maps queue timeout_phase through Exception#cause to service unavailable' do
      root = Html2rss::RequestService::RequestTimedOut.new('capacity', timeout_phase: 'queue')
      wrapped = StandardError.new('wrapped')
      allow(wrapped).to receive(:cause).and_return(root)

      expect(described_class.classify(wrapped)).to eq(described_class::Decisions::SERVICE_UNAVAILABLE)
    end

    it 'returns internal server error decision for unrelated errors' do
      expect(described_class.classify(StandardError.new('boom'))).to eq(described_class::Decisions::INTERNAL_SERVER_ERROR)
    end

    it 'classifies UnauthorizedError' do
      expect(described_class.classify(Html2rss::Web::UnauthorizedError.new)).to have_attributes(
        status: 401,
        code: 'UNAUTHORIZED',
        kind: 'auth',
        retryable: false,
        next_action: 'enter_token'
      )
    end

    {
      Html2rss::InvalidOption => 'limit must be an Integer in 1..100, got 0',
      Html2rss::InvalidUrl => 'URL must be absolute'
    }.each do |error_class, message|
      it "passes the #{error_class} message through as a 400 client error", :aggregate_failures do
        expect(described_class.classify(error_class.new(message))).to have_attributes(
          status: 400, code: 'BAD_REQUEST', message:, kind: 'input', cacheable: false, retryable: false
        )
      end
    end

    it 'classifies BadRequestError' do
      expect(described_class.classify(Html2rss::Web::BadRequestError.new('Bad format'))).to have_attributes(
        status: 400,
        code: 'BAD_REQUEST',
        message: 'Bad format',
        kind: 'input',
        retryable: false,
        next_action: 'correct_input'
      )
    end

    it 'classifies TooManyRequestsError' do
      expect(described_class.classify(Html2rss::Web::TooManyRequestsError.new)).to have_attributes(
        status: 429,
        code: 'TOO_MANY_REQUESTS',
        kind: 'client',
        retryable: true
      )
    end

    it 'classifies HealthCheckFailedError' do
      expect(described_class.classify(Html2rss::Web::HealthCheckFailedError.new)).to have_attributes(
        status: 500,
        code: 'INTERNAL_SERVER_ERROR',
        kind: 'server',
        retryable: false,
        next_action: 'none'
      )
    end

    it 'handles every core error kind except :other' do
      handled = described_class::CORE_KIND_HANDLERS.keys + described_class::CORE_KIND_DECISIONS.keys

      expect(Html2rss::ErrorKind::ALL.keys - [:other] - handled).to be_empty
    end

    it 'classifies web-owned Async timeouts as gateway timeouts' do
      expect(described_class.classify(Async::TimeoutError.new)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'finds an Async timeout wrapped by an unrelated error' do
      wrapped = begin
        begin
          raise Async::TimeoutError
        rescue Async::TimeoutError
          raise ArgumentError, 'wrapper'
        end
      rescue ArgumentError => error
        error
      end

      expect(described_class.classify(wrapped)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'returns the forbidden decision for PrivateNetworkDenied' do
      error = Html2rss::RequestService::PrivateNetworkDenied.new('private network blocked')

      expect(described_class.classify(error)).to eq(described_class::Decisions::PRIVATE_NETWORK_DENIED)
    end

    it 'leaves raw transport errors core did not translate as internal errors', :aggregate_failures do
      [Errno::ECONNREFUSED.new, HTTPX::ConnectionError.new('reset'), SocketError.new('dns')].each do |error|
        expect(described_class.classify(error)).to eq(described_class::Decisions::INTERNAL_SERVER_ERROR)
      end
    end
  end

  describe 'Diagnostics' do
    let(:diagnostic_error) do
      Html2rss::NoItemsError.new(
        attempts: [
          {
            strategy: :default,
            items_count: 0,
            transport_meta: {
              'request_id' => 'req-123',
              'render_ms' => 45,
              'strategy_used' => 'default',
              'timeout_phase' => 'work'
            }
          }
        ]
      )
    end

    it 'extracts strategy attempts and transport meta when present', :aggregate_failures do
      diagnostics = described_class::Diagnostics.from_error(diagnostic_error)
      expect(diagnostics).to have_attributes(
        request_id: 'req-123', render_ms: 45, strategy_used: 'default', timeout_phase: 'work'
      )
      expect(diagnostics.strategy_attempts.size).to eq(1)
      expect(diagnostics.to_h).to include(
        strategy_attempts: diagnostics.strategy_attempts,
        request_id: 'req-123', render_ms: 45, strategy_used: 'default', timeout_phase: 'work'
      )
    end

    it 'copies surface_category from NoItemsError on the chain' do
      error = Html2rss::NoItemsError.new(
        attempts: [{ strategy: :default, items_count: 0 }],
        surface_category: :app_shell
      )

      expect(described_class::Diagnostics.from_error(error).to_h).to include(
        surface_category: :app_shell,
        strategy_attempts: [{ strategy: :default, items_count: 0 }]
      )
    end

    it 'prefers transport_meta timeout_phase over RequestTimedOut on the chain' do
      timed_out = Html2rss::RequestService::RequestTimedOut.new('queued', timeout_phase: 'queue')
      allow(diagnostic_error).to receive(:cause).and_return(timed_out)

      expect(described_class::Diagnostics.from_error(diagnostic_error).timeout_phase).to eq('work')
    end

    it 'falls back to RequestTimedOut#timeout_phase when transport_meta omits it' do
      error = Html2rss::NoItemsError.new(
        attempts: [{ strategy: :botasaurus, items_count: 0,
                     transport_meta: { 'request_id' => 'req-9', 'error_category' => 'timeout' } }]
      )
      allow(error).to receive(:cause).and_return(
        Html2rss::RequestService::RequestTimedOut.new('capacity', timeout_phase: 'boot')
      )

      expect(described_class::Diagnostics.from_error(error)).to have_attributes(
        request_id: 'req-9', error_category: 'timeout', timeout_phase: 'boot'
      )
    end

    it 'emits timeout_phase from RequestTimedOut when attempts are absent' do
      error = Html2rss::RequestService::RequestTimedOut.new('queued too long', timeout_phase: 'queue')

      expect(described_class::Diagnostics.from_error(error).to_h).to eq(timeout_phase: 'queue')
    end

    it 'returns empty diagnostics when no attempts are present' do
      expect(described_class::Diagnostics.from_error(StandardError.new('boom'))).to eq(
        described_class::Diagnostics.empty
      )
    end

    it 'prefers non-empty DecidedError diagnostics over chain digging' do
      carried = described_class::Diagnostics.from_attempts(
        [{ strategy: :botasaurus, items_count: 0, error_class: 'Timeout::Error' }]
      )
      decided = described_class::DecidedError.new(described_class::Decisions::EXTRACTION_EMPTY, diagnostics: carried)

      expect(described_class::Diagnostics.from_error(decided)).to eq(carried)
    end

    it 'extracts attempts from RequestTimedOut on the chain', :aggregate_failures do
      attempts = [{ strategy: :default, error_class: 'Html2rss::RequestService::RequestTimedOut', elapsed_ms: 12 }]
      error = Html2rss::RequestService::RequestTimedOut.new('timed out', timeout_phase: 'work')
      error.attempts = attempts

      diagnostics = described_class::Diagnostics.from_error(error)
      expect(diagnostics.strategy_attempts).to eq(attempts)
      expect(diagnostics.timeout_phase).to eq('work')
    end

    it 'extracts attempts from BlockedSurfaceDetected on the chain', :aggregate_failures do
      attempts = [{ strategy: :botasaurus, error_class: 'Html2rss::RequestService::BlockedSurfaceDetected' }]
      error = Html2rss::RequestService::BlockedSurfaceDetected.new('challenge')
      error.attempts = attempts

      expect(described_class::Diagnostics.from_error(error).strategy_attempts).to eq(attempts)
    end

    it 'extracts attempts from ConnectionFailed on the chain', :aggregate_failures,
       if: Html2rss::RequestService.const_defined?(:ConnectionFailed, false) do
      attempts = [{ strategy: :default, error_class: 'Html2rss::RequestService::ConnectionFailed' }]
      error = Html2rss::RequestService::ConnectionFailed.new('refused')
      error.attempts = attempts

      expect(described_class::Diagnostics.from_error(error).strategy_attempts).to eq(attempts)
    end

    it 'combines attempts, transport_meta and timeout_phase from different errors on the chain', :aggregate_failures do
      attempts = [{ strategy: :default, error_class: 'Html2rss::RequestService::RequestTimedOut' }]
      inner = Html2rss::RequestService::RequestTimedOut.new('slow', timeout_phase: 'work')
      inner.attempts = attempts
      outer = Html2rss::Error.new('outer')
      outer.transport_meta = { request_id: 'req-outer' }
      allow(outer).to receive(:cause).and_return(inner)

      expect(described_class::Diagnostics.from_error(outer)).to have_attributes(
        strategy_attempts: attempts, request_id: 'req-outer', timeout_phase: 'work'
      )
    end

    it 'extracts transport_meta without attempts from Html2rss::Error on the chain', :aggregate_failures do
      error = Html2rss::RequestService::RequestTimedOut.new('queued', timeout_phase: 'queue')
      error.transport_meta = { request_id: 'req-direct', render_ms: 99, strategy_used: 'botasaurus' }

      expect(described_class::Diagnostics.from_error(error)).to have_attributes(
        request_id: 'req-direct', render_ms: 99, strategy_used: 'botasaurus', timeout_phase: 'queue'
      )
      expect(described_class::Diagnostics.from_error(error).strategy_attempts).to eq([])
    end
  end

  describe '.error_chain' do
    it 'walks causes without looping on cycles' do
      first = StandardError.new('first')
      second = StandardError.new('second')
      allow(first).to receive(:cause).and_return(second)
      allow(second).to receive(:cause).and_return(first)

      expect(described_class.error_chain(first)).to eq([first, second])
    end
  end

  describe '.classify (HTTP errors)' do
    def decision(error) = described_class.classify(error)

    it 'maps 401 to an auth decision', :aggregate_failures do
      expect(decision(Html2rss::Web::UnauthorizedError.new('nope'))).to have_attributes(
        status: 401, code: 'UNAUTHORIZED', message: 'nope', kind: 'auth', cacheable: false,
        retryable: false, next_action: 'enter_token', retry_action: 'none'
      )
    end

    it 'maps 429 to a retryable client decision with a default message', :aggregate_failures do
      expect(decision(Html2rss::Web::TooManyRequestsError.new)).to have_attributes(
        status: 429, kind: 'client', retryable: true, next_action: 'retry', retry_action: 'primary',
        message: Html2rss::Web::TooManyRequestsError::DEFAULT_MESSAGE
      )
      blank = Html2rss::Web::TooManyRequestsError.new(Html2rss::Web::TooManyRequestsError.name)
      expect(decision(blank).message).to eq('Too many requests. Wait before retrying.')
    end

    it 'maps 400 and 403 to input decisions', :aggregate_failures do
      [[Html2rss::Web::BadRequestError, 400], [Html2rss::Web::ForbiddenError, 403]].each do |klass, status|
        expect(decision(klass.new('msg'))).to have_attributes(
          status:, kind: 'input', retryable: false, next_action: 'correct_input', retry_action: 'none', message: 'msg'
        )
      end
    end

    it 'maps health check failures to a non-retryable server decision' do
      expect(decision(Html2rss::Web::HealthCheckFailedError.new)).to have_attributes(
        kind: 'server', retryable: false, next_action: 'none', retry_action: 'none'
      )
    end

    it 'maps other HTTP errors to retryable server decisions', :aggregate_failures do
      expect(decision(Html2rss::Web::InternalServerError.new('oops'))).to have_attributes(
        status: 500, kind: 'server', retryable: true, next_action: 'retry', retry_action: 'primary', message: 'oops'
      )
    end

    it 'falls back to the class default message when the message is blank or the class name', :aggregate_failures do
      klass = Html2rss::Web::BadRequestError
      expect(decision(klass.new).message).to eq(klass::DEFAULT_MESSAGE)
      expect(decision(klass.new('')).message).to eq(klass::DEFAULT_MESSAGE)
      expect(decision(klass.new(klass.name)).message).to eq(klass::DEFAULT_MESSAGE)
    end

    it 'never caches classified HTTP errors' do
      expect(decision(Html2rss::Web::BadRequestError.new('x')).cacheable).to be(false)
    end
  end

  describe '.classify (transport and validation)' do
    def decision(error) = described_class.classify(error)

    let(:core_kind_table) do
      rs = Html2rss::RequestService
      {
        Html2rss::Config::InvalidConfig => [400, 'BAD_REQUEST'], Html2rss::InvalidUrl => [400, 'BAD_REQUEST'],
        rs::DeterministicHttpStatus => [502, 'UPSTREAM_ERROR'], rs::MalformedResponse => [502, 'UPSTREAM_ERROR'],
        rs::BotasaurusServiceFailed => [502, 'UPSTREAM_ERROR'],
        rs::ConnectionFailed => [502, 'UPSTREAM_UNREACHABLE'],
        rs::BotasaurusConnectionFailed => [503, 'SCRAPER_UNAVAILABLE'],
        rs::BotasaurusNotConfigured => [503, 'SCRAPER_UNCONFIGURED'],
        rs::ResponseTooLarge => [422, 'FETCH_LIMIT_EXCEEDED'],
        rs::RedirectLimitReached => [422, 'FETCH_LIMIT_EXCEEDED'],
        rs::RequestBudgetExceeded => [422, 'FETCH_LIMIT_EXCEEDED'], rs::RequestTimedOut => [504, 'GATEWAY_TIMEOUT'],
        rs::PrivateNetworkDenied => [403, 'FORBIDDEN'], rs::BlockedSurfaceDetected => [422, 'BLOCKED_SURFACE'],
        rs::CrossOriginFollowUpDenied => [422, 'BLOCKED_SURFACE'], Html2rss::NoItemsError => [422, 'EXTRACTION_EMPTY']
      }
    end

    it 'maps invalid caller input from the gem to a 400 with the gem message', :aggregate_failures do
      expect(decision(Html2rss::InvalidOption.new('bad option'))).to have_attributes(
        status: 400, code: 'BAD_REQUEST', message: 'bad option', cacheable: false, kind: 'input'
      )
      expect(decision(Html2rss::InvalidUrl.new('bad url'))).to have_attributes(status: 400,
                                                                               message: 'bad url')
    end

    it 'maps private network denial to a cacheable 403', :aggregate_failures do
      expect(decision(Html2rss::RequestService::PrivateNetworkDenied.new('x'))).to eq(
        described_class::Decisions::PRIVATE_NETWORK_DENIED
      )
      expect(described_class::Decisions::PRIVATE_NETWORK_DENIED).to have_attributes(status: 403, cacheable: true)
    end

    it 'maps an unresolvable host to an uncached 422 without retry', :aggregate_failures do
      expect(decision(Html2rss::RequestService::UnresolvableHost.new('x'))).to eq(
        described_class::Decisions::UNRESOLVABLE_HOST
      )
      expect(described_class::Decisions::UNRESOLVABLE_HOST).to have_attributes(
        status: 422, code: 'UNRESOLVABLE_HOST', cacheable: false, retryable: false, retry_action: 'none',
        message: 'That address could not be found. Check it for typos, or try again later.'
      )
    end

    it 'finds a core timeout through the cause chain' do
      outer = begin
        begin
          raise Html2rss::RequestService::RequestTimedOut, 'inner'
        rescue Html2rss::RequestService::RequestTimedOut
          raise StandardError, 'outer'
        end
      rescue StandardError => error
        error
      end

      expect(decision(outer)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'maps queue and boot request timeouts to SERVICE_UNAVAILABLE and others to GATEWAY_TIMEOUT',
       :aggregate_failures do
      %w[queue boot].each do |phase|
        error = Html2rss::RequestService::RequestTimedOut.new('t', timeout_phase: phase)
        expect(decision(error)).to eq(described_class::Decisions::SERVICE_UNAVAILABLE)
      end
      other = Html2rss::RequestService::RequestTimedOut.new('t', timeout_phase: 'read')
      expect(decision(other)).to eq(described_class::Decisions::GATEWAY_TIMEOUT)
    end

    it 'maps every core error kind to one decision', :aggregate_failures do
      core_kind_table.each do |klass, (status, code)|
        expect(decision(klass.new('x'))).to have_attributes(status:, code:), klass.name
      end
    end

    it 'passes core config messages through as the 400 message' do
      expect(decision(Html2rss::Config::InvalidConfig.new('selectors.items.selector [blank]')).message)
        .to eq('selectors.items.selector [blank]')
    end

    it 'leaves kind :other core errors to the internal-error fallback' do
      expect(decision(Html2rss::Error.new('x'))).to eq(described_class::Decisions::INTERNAL_SERVER_ERROR)
    end

    it 'decides by the outermost core error on the chain' do
      outer = begin
        begin
          raise Html2rss::RequestService::RequestTimedOut, 'inner'
        rescue Html2rss::RequestService::RequestTimedOut
          raise Html2rss::NoItemsError, 'outer'
        end
      rescue Html2rss::Error => error
        error
      end

      expect(decision(outer)).to eq(described_class::Decisions::EXTRACTION_EMPTY)
    end

    it 'classifies unknown errors as internal server errors', :aggregate_failures do
      expect(decision(StandardError.new('x'))).to eq(described_class::Decisions::INTERNAL_SERVER_ERROR)
      expect(described_class::Decisions::INTERNAL_SERVER_ERROR).to have_attributes(status: 500, kind: 'server',
                                                                                   cacheable: false)
    end
  end

  describe '.error_chain (ordering and cycles)' do
    it 'walks causes in order and stops on cycles', :aggregate_failures do
      inner = StandardError.new('inner')
      outer = StandardError.new('outer')
      allow(outer).to receive(:cause).and_return(inner)
      allow(inner).to receive(:cause).and_return(outer)

      expect(described_class.error_chain(outer)).to eq([outer, inner])
      expect(described_class.error_chain(nil)).to eq([])
    end
  end

  describe described_class::Decision do
    it 'maps decision codes to empty reasons', :aggregate_failures do
      mapping = {
        'BLOCKED_SURFACE' => 'blocked_surface', 'FORBIDDEN' => 'forbidden',
        'BAD_REQUEST' => 'invalid_input', 'EXTRACTION_EMPTY' => 'content_extraction_empty'
      }
      mapping.each do |code, reason|
        expect(Html2rss::Web::ErrorClassifier::Decisions::EXTRACTION_EMPTY.with(code:).empty_reason).to eq(reason)
      end
    end
  end

  describe described_class::Diagnostics do
    it 'is empty without attempts', :aggregate_failures do
      expect(described_class.from_attempts(nil)).to equal(described_class.empty)
      expect(described_class.from_attempts([])).to equal(described_class.empty)
      expect(described_class.from_error(StandardError.new('x'))).to equal(described_class.empty)
    end

    it 'expands the last transport meta (symbol or string keys)', :aggregate_failures do
      attempts = [{ transport_meta: { request_id: 'old' } },
                  { 'transport_meta' => { 'request_id' => 'r1', 'strategy_used' => 'default', render_ms: 12,
                                          error_category: 'dns', timeout_phase: 'read' } }]
      diagnostics = described_class.from_attempts(attempts)

      expect(diagnostics).to have_attributes(
        strategy_attempts: attempts, request_id: 'r1', strategy_used: 'default', render_ms: 12,
        error_category: 'dns', timeout_phase: 'read', surface_category: nil
      )
    end

    it 'omits blank fields from the sparse hash', :aggregate_failures do
      diagnostics = described_class.from_attempts([{ transport_meta: { request_id: 'r' } }])

      expect(diagnostics.to_h).to eq(strategy_attempts: [{ transport_meta: { request_id: 'r' } }], request_id: 'r')
      expect(described_class.empty.to_h).to eq({})
    end

    it 'digs the surface category from NoItemsError in the chain' do
      error = Html2rss::NoItemsError.new(attempts: [], surface_category: :app_shell)

      expect(described_class.from_error(error).surface_category).to eq(:app_shell)
    end

    it 'prefers carried DecidedError diagnostics when non-empty', :aggregate_failures do
      carried = described_class.from_attempts([{ transport_meta: { request_id: 'carried' } }])
      decided = Html2rss::Web::ErrorClassifier::DecidedError.new(Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE,
                                                                 diagnostics: carried)

      expect(described_class.from_error(decided)).to equal(carried)
      empty = Html2rss::Web::ErrorClassifier::DecidedError.new(Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE)
      expect(described_class.from_error(empty)).to equal(described_class.empty)
    end

    it 'takes the timeout phase from a RequestTimedOut in the chain' do
      error = Html2rss::RequestService::RequestTimedOut.new('t', timeout_phase: 'queue')

      expect(described_class.from_error(error).timeout_phase).to eq('queue')
    end
  end

  describe described_class::DecidedError do
    it 'carries the decision, diagnostics and decision message', :aggregate_failures do
      diagnostics = Html2rss::Web::ErrorClassifier::Diagnostics.from_attempts([{ transport_meta: { request_id: 'r' } }])
      decision = Html2rss::Web::ErrorClassifier::Decisions::BLOCKED_SURFACE
      error = described_class.new(decision, diagnostics:)

      expect(error.message).to eq(decision.message)
      expect(error.decision).to equal(decision)
      expect(error.diagnostics).to equal(diagnostics)
      expect(described_class.new(decision).diagnostics).to equal(Html2rss::Web::ErrorClassifier::Diagnostics::EMPTY)
    end
  end

  describe 'Decision#log_level' do
    it 'warns below 500 and errors from 500', :aggregate_failures do
      meta = { kind: :k, retryable: false, next_action: nil, retry_action: nil }
      decision = ->(status) { Html2rss::Web::ErrorClassifier::Decision.of(status, 'X', 'm', **meta) }

      client = [404, 499].map { decision.call(it) }
      server = [500, 503].map { decision.call(it) }

      expect(client).to all(have_attributes(server_error?: false, log_level: :warn))
      expect(server).to all(have_attributes(server_error?: true, log_level: :error))
    end
  end
end
