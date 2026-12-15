# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Html2rss::Web::FeedToken do
  describe Html2rss::Web::FeedToken::Signer do
    describe '.create' do
      it 'versions customize claims and leaves plain tokens unversioned', :aggregate_failures do
        create = ->(**claims) { described_class.create(username: 'a', url: 'https://example.com', secret_key: 's', **claims) }

        expect(create.call(selectors: { items: { selector: 'a' } }).customize_version).to eq(1)
        expect(create.call(options: { channel: { language: 'de' } }).customize_version).to eq(1)
        expect(create.call.customize_version).to be_nil
      end

      it 'creates a valid feed token' do
        token = described_class.create(
          username: 'alice',
          url: 'https://example.com/feed',
          secret_key: 'test-secret',
          strategy: 'some_strategy'
        )

        expect(token).to be_a(Html2rss::Web::FeedToken)
        expect(token.username).to eq('alice')
      end

      it 'stores the normalized attributes' do
        token = described_class.create(
          username: 'alice',
          url: 'https://example.com/feed',
          secret_key: 'test-secret',
          strategy: 'some_strategy'
        )

        expect(token.url).to eq('https://example.com/feed')
        expect(token.strategy).to eq('some_strategy')
      end

      it 'signs the token' do
        token = described_class.create(
          username: 'alice',
          url: 'https://example.com/feed',
          secret_key: 'test-secret',
          strategy: 'some_strategy'
        )

        expect(token.signature).not_to be_nil
      end

      it 'returns nil for invalid username' do
        token = described_class.create(
          username: '',
          url: 'https://example.com/feed',
          secret_key: 'test-secret'
        )

        expect(token).to be_nil
      end

      it 'returns nil for invalid url' do
        token = described_class.create(
          username: 'alice',
          url: 'not-a-url',
          secret_key: 'test-secret'
        )

        expect(token).to be_nil
      end
    end

    describe '.create (input boundaries)' do
      def create(**overrides)
        described_class.create(
          username: 'alice', url: 'https://example.com/feed', secret_key: 'test-secret', **overrides
        )
      end

      it 'accepts usernames up to 100 characters of [A-Za-z0-9_-]', :aggregate_failures do
        expect(create(username: 'a' * 100)).not_to be_nil
        expect(create(username: "#{'a' * 99}!")).to be_nil
        expect(create(username: 'a' * 101)).to be_nil
        expect(create(username: 'Az09_-')).not_to be_nil
      end

      it 'rejects usernames with characters outside the allowed set or non-strings', :aggregate_failures do
        expect(create(username: "alice\nbob")).to be_nil
        expect(create(username: 'alice bob')).to be_nil
        expect(create(username: nil)).to be_nil
        expect(create(username: :alice)).to be_nil
      end

      it 'accepts strategies up to 50 characters of [a-z0-9_]', :aggregate_failures do
        expect(create(strategy: 'a' * 50)).not_to be_nil
        expect(create(strategy: 'a' * 51)).to be_nil
        expect(create(strategy: 'a0_')).not_to be_nil
        expect(create(strategy: 'A')).to be_nil
        expect(create(strategy: 'a-b')).to be_nil
        expect(create(strategy: "a\nb")).to be_nil
        expect(create(strategy: '')).to be_nil
        expect(create(strategy: :abc)).to be_nil
        expect(create(strategy: nil)).not_to be_nil
      end

      it 'accepts String subclasses for username, strategy and secret key', :aggregate_failures do
        subclass = Class.new(String)

        expect(create(username: subclass.new('alice'))).not_to be_nil
        expect(create(strategy: subclass.new('abc'))).not_to be_nil
        expect(create(secret_key: subclass.new('test-secret'))).not_to be_nil
        expect(described_class.valid_signature?(create, subclass.new('test-secret'))).to be(true)
      end

      it 'rejects missing or empty secret keys', :aggregate_failures do
        expect(create(secret_key: '')).to be_nil
        expect(create(secret_key: nil)).to be_nil
        expect(create(secret_key: :secret)).to be_nil
      end

      it 'expires at now + expires_in (default DEFAULT_EXPIRY)', :aggregate_failures do
        now = Time.now.to_i
        allow(Time).to receive(:now).and_return(Time.at(now))

        expect(create.expires_at).to eq(now + Html2rss::Web::FeedToken::DEFAULT_EXPIRY)
        expect(create(expires_in: 60).expires_at).to eq(now + 60)
      end

      it 'signs with HMAC-SHA256 over the JSON payload, including strategy only when present', :aggregate_failures do
        now = Time.now.to_i
        allow(Time).to receive(:now).and_return(Time.at(now))
        base = { username: 'alice', url: 'https://example.com/feed', expires_at: now + 10 }
        sign = ->(payload) { OpenSSL::HMAC.hexdigest('SHA256', 'test-secret', JSON.generate(payload)) }

        expect(create(expires_in: 10).signature).to eq(sign.call(base))
        expect(create(expires_in: 10, strategy: 'faraday').signature).to eq(sign.call(base.merge(strategy: 'faraday')))
      end

      it 'keeps the strategy in the signed payload so it cannot be swapped', :aggregate_failures do
        token = create(strategy: 'faraday')
        tampered = token.with(strategy: 'browserless')
        stripped = token.with(strategy: nil)

        expect(described_class.valid_signature?(token, 'test-secret')).to be(true)
        expect(described_class.valid_signature?(tampered, 'test-secret')).to be(false)
        expect(described_class.valid_signature?(stripped, 'test-secret')).to be(false)
      end
    end

    describe '.validate_decoded' do
      let(:secret_key) { 'test-secret' }
      let(:url) { 'https://example.com/feed' }
      let(:token) do
        described_class.create(
          username: 'alice',
          url:,
          secret_key:,
          strategy: 'some_strategy'
        )
      end

      it 'returns the token when signature, url, and expiry are valid' do
        expect(described_class.validate_decoded(token, url, secret_key)).to eq(token)
      end

      it 'returns nil for wrong url' do
        expect(described_class.validate_decoded(token, 'https://different.com', secret_key)).to be_nil
      end

      it 'returns nil for wrong secret' do
        expect(described_class.validate_decoded(token, url, 'wrong-secret')).to be_nil
      end

      it 'returns nil for expired tokens' do
        expired = described_class.create(username: 'alice', url:, secret_key:, expires_in: -10)

        expect(described_class.validate_decoded(expired, url, secret_key)).to be_nil
      end

      it 'returns nil when token is nil' do
        expect(described_class.validate_decoded(nil, url, secret_key)).to be_nil
      end
    end

    describe '.valid_signature?' do
      it 'checks the signature against the payload' do
        token = described_class.create(
          username: 'alice',
          url: 'https://example.com/feed',
          secret_key: 'test-secret'
        )

        expect(described_class.valid_signature?(token, 'test-secret')).to be(true)
        expect(described_class.valid_signature?(token, 'wrong-secret')).to be(false)
      end

      it 'rejects blank or non-string secrets', :aggregate_failures do
        token = described_class.create(username: 'alice', url: 'https://example.com/feed', secret_key: 'test-secret')

        expect(described_class.valid_signature?(token, '')).to be(false)
        expect(described_class.valid_signature?(token, nil)).to be(false)
        expect(described_class.valid_signature?(token, 123)).to be(false)
      end

      it 'rejects missing or differently sized signatures', :aggregate_failures do
        token = described_class.create(username: 'alice', url: 'https://example.com/feed', secret_key: 'test-secret')

        expect(described_class.valid_signature?(token.with(signature: nil), 'test-secret')).to be(false)
        expect(described_class.valid_signature?(token.with(signature: token.signature[0..-2]), 'test-secret'))
          .to be(false)
        expect(described_class.valid_signature?(token.with(signature: "#{token.signature}0"), 'test-secret'))
          .to be(false)
      end

      it 'rejects tokens forged with an empty secret' do
        forged = described_class.create(username: 'alice', url: 'https://example.com/feed', secret_key: 'x')
        payload = { username: 'alice', url: forged.url, expires_at: forged.expires_at }
        forged = forged.with(signature: OpenSSL::HMAC.hexdigest('SHA256', '', JSON.generate(payload)))

        expect(described_class.valid_signature?(forged, '')).to be(false)
      end

      it 'rejects same-length signatures that differ' do
        token = described_class.create(username: 'alice', url: 'https://example.com/feed', secret_key: 'test-secret')
        flipped = token.signature.sub(/.\z/) { |c| c == '0' ? '1' : '0' }

        expect(described_class.valid_signature?(token.with(signature: flipped), 'test-secret')).to be(false)
      end
    end
  end

  describe Html2rss::Web::FeedToken::Codec do
    let(:token) do
      Html2rss::Web::FeedToken::Signer.create(
        username: 'alice',
        url: 'https://example.com/feed',
        secret_key: 'test-secret',
        strategy: 'some_strategy'
      )
    end

    describe '.decode' do
      it 'decodes valid payloads' do
        expect(described_class.decode(described_class.encode(token))).to eq(token)
      end

      it 'rejects invalid strings' do
        expect(described_class.decode('invalid')).to be_nil
      end

      def wire_token(padding)
        document = { p: { u: padding, l: 'https://example.com', e: 4_000_000_000 }, s: 'sig' }
        Base64.urlsafe_encode64(Zlib::Deflate.deflate(document.to_json))
      end

      it 'rejects well-formed tokens that inflate past the cap', :aggregate_failures do
        encoded = wire_token('a' * described_class::MAX_INFLATED_BYTES)

        expect(encoded.bytesize).to be < described_class::MAX_ENCODED_BYTES
        expect(described_class.decode(encoded)).to be_nil
        expect(Html2rss::Web::FeedToken.validate(encoded)).to be_nil
      end

      it 'still decodes a well-formed token just under the cap' do
        padding = 'a' * (described_class::MAX_INFLATED_BYTES - 100)

        expect(described_class.decode(wire_token(padding))&.username).to eq(padding)
      end

      it 'stops inflating shortly after the cap is passed' do
        inflated = 0
        allow(described_class).to receive(:append_bounded).and_wrap_original do |original, output, chunk|
          inflated += chunk.bytesize
          original.call(output, chunk)
        end

        described_class.decode(wire_token('a' * (described_class::MAX_INFLATED_BYTES * 100)))

        expect(inflated).to be_between(1, described_class::MAX_INFLATED_BYTES * 3)
      end

      it 'rejects encoded tokens over the wire cap without inflating', :aggregate_failures do
        encoded = wire_token(SecureRandom.base64(described_class::MAX_ENCODED_BYTES))
        allow(Zlib::Inflate).to receive(:new).and_call_original

        expect(encoded.bytesize).to be > described_class::MAX_ENCODED_BYTES
        expect(described_class.decode(encoded)).to be_nil
        expect(Zlib::Inflate).not_to have_received(:new)
      end

      it 'round-trips a token with a maximum-length URL' do
        url = "https://example.com/#{'a' * (Html2rss::Web::UrlValidator::MAX_URL_LENGTH - 20)}"
        long = Html2rss::Web::FeedToken::Signer.create(username: 'a' * 100, url:, secret_key: 'test-secret',
                                                       strategy: 's' * 50)

        expect(described_class.decode(described_class.encode(long))).to eq(long)
      end

      it 'rejects nil payloads' do
        expect(described_class.decode(nil)).to be_nil
      end

      def padded_wire_token(inflated_size)
        json = { p: { u: 'alice', l: 'https://example.com', e: 4_000_000_000 }, s: 'sig' }.to_json
        Base64.urlsafe_encode64(Zlib::Deflate.deflate(json.ljust(inflated_size)))
      end

      it 'accepts exactly the inflated cap and rejects one byte more', :aggregate_failures do
        max = described_class::MAX_INFLATED_BYTES

        expect(described_class.decode(padded_wire_token(max))&.username).to eq('alice')
        expect(described_class.decode(padded_wire_token(max + 1))).to be_nil
      end

      it 'holds the 20 KB inflated bound: 20_480 bytes decode, 20_481 do not', :aggregate_failures do
        expect(described_class.decode(padded_wire_token(20_480))&.username).to eq('alice')
        expect(described_class.decode(padded_wire_token(20_481))).to be_nil
      end

      it 'round-trips a worst-case token with a maximum URL, selectors and options' do
        url = "https://example.com/#{"\u0001" * (Html2rss::Web::UrlValidator::MAX_URL_LENGTH - 20)}"
        selectors = { items: { selector: 'a' * (Html2rss::Web::SelectorsDocument::MAX_BYTES - 30) } }
        options = { channel: { time_zone: 'b' * (Html2rss::Web::CustomizeOptionsDocument::MAX_BYTES - 30) } }
        long = Html2rss::Web::FeedToken.new(username: 'a' * 100, url:, expires_at: 4_000_000_000, signature: 'f' * 64,
                                            strategy: 's' * 50, selectors:, options:, customize_version: 1)

        expect(described_class.decode(described_class.encode(long))).to eq(long)
      end

      it 'accepts an encoded token exactly at the wire cap and rejects one byte more', :aggregate_failures do
        encoded = described_class.encode(token)

        stub_const("#{described_class}::MAX_ENCODED_BYTES", encoded.bytesize)
        expect(described_class.decode(encoded)).to eq(token)
        stub_const("#{described_class}::MAX_ENCODED_BYTES", encoded.bytesize - 1)
        expect(described_class.decode(encoded)).to be_nil
      end

      it 'rejects streams missing their checksum even when the inflated prefix is a valid token' do
        json = { p: { u: 'alice', l: 'https://example.com', e: 4_000_000_000 }, s: 'sig' }.to_json
        complete = Zlib::Deflate.deflate(json)

        expect(described_class.decode(Base64.urlsafe_encode64(complete))).not_to be_nil
        expect(described_class.decode(Base64.urlsafe_encode64(complete[0..-5]))).to be_nil
      end

      it 'closes every inflater it opens, including when the cap is exceeded', :aggregate_failures do
        inflaters = []
        allow(Zlib::Inflate).to(receive(:new).and_wrap_original { |original| original.call.tap { inflaters << it } })

        described_class.decode(described_class.encode(token))
        described_class.decode(wire_token('a' * described_class::MAX_INFLATED_BYTES))

        expect(inflaters.size).to eq(2)
        expect(inflaters).to all(be_closed)
      end

      it 'rejects payloads with incorrect types', :aggregate_failures do
        invalid_payloads = [
          { u: 'alice', l: 'https://example.com/feed', e: '123456' },
          { u: 123, l: 'https://example.com/feed', e: 123_456 },
          { u: 'alice', l: 123, e: 123_456 },
          { u: 'alice', l: 'https://example.com/feed', e: 123_456, t: 123 }
        ]

        invalid_payloads.each do |payload|
          bad_token = Base64.urlsafe_encode64(
            Zlib::Deflate.deflate({ p: payload, s: 'sig' }.to_json)
          )
          expect(described_class.decode(bad_token)).to be_nil
        end
      end
    end

    describe '.decode (payload validation)' do
      def encode_document(document)
        Base64.urlsafe_encode64(Zlib::Deflate.deflate(document.to_json))
      end

      let(:payload) { { u: 'alice', l: 'https://example.com/feed', e: 123_456 } }

      it 'accepts payloads without a strategy and with a string strategy', :aggregate_failures do
        expect(described_class.decode(encode_document({ p: payload, s: 'sig' })))
          .to have_attributes(username: 'alice', url: 'https://example.com/feed', expires_at: 123_456,
                              signature: 'sig', strategy: nil)
        expect(described_class.decode(encode_document({ p: payload.merge(t: 'faraday'), s: 'sig' })).strategy)
          .to eq('faraday')
      end

      it 'rejects documents that are not objects', :aggregate_failures do
        expect(described_class.decode(encode_document([1, 2]))).to be_nil
        expect(described_class.decode(encode_document('str'))).to be_nil
      end

      it 'rejects missing, empty or non-string signatures', :aggregate_failures do
        expect(described_class.decode(encode_document({ p: payload }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload, s: '' }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload, s: 1 }))).to be_nil
      end

      it 'rejects non-object or incomplete payloads', :aggregate_failures do
        expect(described_class.decode(encode_document({ p: 'x', s: 'sig' }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload.except(:u), s: 'sig' }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload.except(:l), s: 'sig' }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload.except(:e), s: 'sig' }))).to be_nil
        expect(described_class.decode(encode_document({ p: payload.merge(e: 1.5), s: 'sig' }))).to be_nil
      end

      it 'returns nil for corrupt zlib, base64 and JSON content', :aggregate_failures do
        expect(described_class.decode(Base64.urlsafe_encode64('not zlib'))).to be_nil
        expect(described_class.decode(Base64.urlsafe_encode64(Zlib::Deflate.deflate('{nope')))).to be_nil
        expect(described_class.decode(Base64.urlsafe_encode64(Zlib::Deflate.deflate('{"p":')[0..-3]))).to be_nil
        expect(described_class.decode('%%%')).to be_nil
      end
    end

    describe 'wire format compatibility' do
      it 'omits the strategy key when the token has none' do
        bare = token.with(strategy: nil)
        document = JSON.parse(Zlib::Inflate.inflate(Base64.urlsafe_decode64(described_class.encode(bare))))

        expect(document['p'].keys).to contain_exactly('u', 'l', 'e')
      end

      it 'round-trips zlib+base64 JSON with p/s and u/l/e/t keys' do
        encoded = described_class.encode(token)
        inflated = Zlib::Inflate.inflate(Base64.urlsafe_decode64(encoded))
        document = JSON.parse(inflated, symbolize_names: true)

        expect(document.keys).to contain_exactly(:p, :s)
        expect(document).to include(
          p: a_hash_including(u: 'alice', l: 'https://example.com/feed', t: 'some_strategy', e: kind_of(Integer)),
          s: token.signature
        )
      end
    end
  end

  describe 'signed customize options' do
    let(:options) { { filters: { exclude: [{ field: 'title', contains: 'Ad' }] }, channel: { language: 'de' } } }
    let(:secret) { 'test-secret' }

    def token_with(options)
      Html2rss::Web::FeedToken::Signer.create(
        username: 'alice', url: 'https://example.com/feed', secret_key: secret, options:
      )
    end

    def wire(token)
      JSON.parse(Zlib::Inflate.inflate(Base64.urlsafe_decode64(Html2rss::Web::FeedToken::Codec.encode(token))))
    end

    it 'round-trips options under the o key and keeps them verifiable', :aggregate_failures do
      token = token_with(options)
      decoded = Html2rss::Web::FeedToken::Codec.decode(Html2rss::Web::FeedToken::Codec.encode(token))

      expect(wire(token)['p']['o']).to eq(JSON.parse(options.to_json))
      expect(decoded.options).to eq(options)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(decoded, secret)).to be(true)
    end

    it 'invalidates the signature when options are swapped or stripped', :aggregate_failures do
      token = token_with(options)

      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(options: { channel: { language: 'en' } }),
                                                               secret)).to be(false)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(options: nil), secret)).to be(false)
    end

    it 'omits the o and v keys without options' do
      expect(wire(token_with(nil))['p'].keys).not_to include('o', 'v')
    end

    it 'mints and signs the customize schema version with the claims', :aggregate_failures do
      token = token_with(options)

      expect(wire(token)['p']['v']).to eq(Html2rss::Web::CustomizeSchema::VERSION)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(customize_version: 2), secret)).to be(false)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(customize_version: nil), secret)).to be(false)
    end

    it 'rejects a non-integer v payload' do
      payload = { p: { u: 'a', l: 'https://example.com', e: 1, o: {}, v: '1' }, s: 'sig' }

      expect(Html2rss::Web::FeedToken::Codec.decode(Base64.urlsafe_encode64(Zlib::Deflate.deflate(payload.to_json))))
        .to be_nil
    end

    it 'refuses to sign non-hash options' do
      expect(token_with('de')).to be_nil
    end

    it 'rejects a non-object o payload' do
      payload = { p: { u: 'a', l: 'https://example.com', e: 1, o: 'x' }, s: 'sig' }

      expect(Html2rss::Web::FeedToken::Codec.decode(Base64.urlsafe_encode64(Zlib::Deflate.deflate(payload.to_json))))
        .to be_nil
    end

    it 'signs selectors and options under stable payload keys' do
      selectors = { items: { selector: 'article' } }
      token = Html2rss::Web::FeedToken::Signer.create(username: 'alice', url: 'https://example.com/feed',
                                                      secret_key: secret, selectors:, options:)
      payload = { username: 'alice', url: 'https://example.com/feed', expires_at: token.expires_at,
                  selectors:, options:, customize_version: 1 }

      expect(token.signature).to eq(OpenSSL::HMAC.hexdigest('SHA256', secret, JSON.generate(payload)))
    end
  end

  describe 'signed selectors' do
    let(:selectors) { { items: { selector: 'article' } } }
    let(:secret) { 'test-secret' }

    def token_with(selectors)
      Html2rss::Web::FeedToken::Signer.create(
        username: 'alice', url: 'https://example.com/feed', secret_key: secret, selectors:
      )
    end

    def decode(token) = Html2rss::Web::FeedToken::Codec.decode(Html2rss::Web::FeedToken::Codec.encode(token))

    it 'round-trips selectors through the wire and keeps them verifiable', :aggregate_failures do
      decoded = decode(token_with(selectors))

      expect(decoded.selectors).to eq(selectors)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(decoded, secret)).to be(true)
    end

    it 'invalidates the signature when selectors are swapped or stripped', :aggregate_failures do
      token = token_with(selectors)

      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(selectors: { items: { selector: 'p' } }),
                                                               secret)).to be(false)
      expect(Html2rss::Web::FeedToken::Signer.valid_signature?(token.with(selectors: nil), secret)).to be(false)
    end

    it 'omits the c key and signs nothing extra without selectors' do
      wire = JSON.parse(Zlib::Inflate.inflate(Base64.urlsafe_decode64(
                                                Html2rss::Web::FeedToken::Codec.encode(token_with(nil))
                                              )))

      expect(wire['p']).not_to have_key('c')
    end

    it 'refuses to sign non-hash selectors' do
      expect(token_with('article')).to be_nil
    end

    it 'rejects a non-object c payload' do
      payload = { p: { u: 'a', l: 'https://example.com', e: 1, c: 'x' }, s: 'sig' }

      expect(Html2rss::Web::FeedToken::Codec.decode(Base64.urlsafe_encode64(Zlib::Deflate.deflate(payload.to_json))))
        .to be_nil
    end
  end

  describe '#valid_for_url?' do
    it 'requires an exact url match', :aggregate_failures do
      token = described_class.new('alice', 'https://example.com/feed', 1, 'sig', nil)

      expect(token.valid_for_url?('https://example.com/feed')).to be(true)
      expect(token.valid_for_url?('https://example.com/feed/')).to be(false)
    end
  end

  describe '#expired?' do
    it 'is not expired at the exact expiry second' do
      now = Time.now.to_i
      allow(Time).to receive(:now).and_return(Time.at(now))

      expect(described_class.new('alice', 'https://example.com/feed', now, 'sig', nil).expired?).to be(false)
    end

    it 'returns true for past timestamps' do
      token = described_class.new('alice', 'https://example.com/feed', Time.now.to_i - 1, 'sig', nil)

      expect(token.expired?).to be(true)
    end

    it 'returns false for future timestamps' do
      token = described_class.new('alice', 'https://example.com/feed', Time.now.to_i + 3600, 'sig', nil)

      expect(token.expired?).to be(false)
    end
  end

  describe '.generate and .validate' do
    let(:context) do
      Html2rss::Web::RequestContext::Context.new(
        request_id: 'r', path: '/', http_method: 'GET', route_group: 'x', actor: nil, strategy: nil,
        started_at: Time.now, monotonic_start: 0
      )
    end

    before do
      Html2rss::Web::RequestContext.clear!
      allow(Html2rss::Web::RuntimeEnv).to receive(:secret_key).and_return('secret')
    end

    after { Html2rss::Web::RequestContext.clear! }

    it 'mints selectors and options into the generated token', :aggregate_failures do
      selectors = { items: { selector: 'article' } }
      options = { channel: { language: 'de' } }
      decoded = Html2rss::Web::FeedToken::Codec.decode(
        described_class.generate('alice', 'https://example.com/feed', selectors:, options:)
      )

      expect(decoded.selectors).to eq(selectors)
      expect(decoded.options).to eq(options)
    end

    it 'round-trips a generated token with its url and strategy', :aggregate_failures do
      allow(Html2rss::Web::SecurityLogger).to receive(:log_token_usage)
      encoded = described_class.generate('alice', 'https://example.com/f', strategy: 'faraday')
      token = described_class.validate(encoded)

      expect(token).to have_attributes(username: 'alice', url: 'https://example.com/f', strategy: 'faraday')
      expect(Html2rss::Web::SecurityLogger).to have_received(:log_token_usage).with(encoded, 'https://example.com/f',
                                                                                    true)
    end

    it 'honours expires_in', :aggregate_failures do
      encoded = described_class.generate('alice', 'https://example.com/f', expires_in: 60)
      decoded = described_class::Codec.decode(encoded)

      expect(decoded.expires_at).to be_within(2).of(Time.now.to_i + 60)
    end

    it 'defaults to the long-lived expiry' do
      decoded = described_class::Codec.decode(described_class.generate('alice', 'https://example.com/f'))

      expect(decoded.expires_at).to be_within(2).of(Time.now.to_i + Html2rss::Web::FeedToken::DEFAULT_EXPIRY)
    end

    it 'returns nil for invalid generation input' do
      expect(described_class.generate('', 'https://example.com/f')).to be_nil
    end

    it 'returns nil for undecodable tokens without logging usage' do
      allow(Html2rss::Web::SecurityLogger).to receive(:log_token_usage)

      expect(described_class.validate('garbage')).to be_nil
      expect(Html2rss::Web::SecurityLogger).not_to have_received(:log_token_usage)
    end

    it 'rejects tokens signed with another secret and logs the failure', :aggregate_failures do
      allow(Html2rss::Web::SecurityLogger).to receive(:log_token_usage)
      encoded = described_class.generate('alice', 'https://example.com/f')
      allow(Html2rss::Web::RuntimeEnv).to receive(:secret_key).and_return('other')

      expect(described_class.validate(encoded)).to be_nil
      expect(Html2rss::Web::SecurityLogger).to have_received(:log_token_usage).with(encoded, 'https://example.com/f',
                                                                                    false)
    end

    it 'assigns the strategy to the request context only when present', :aggregate_failures do
      Html2rss::Web::RequestContext.set!(context)
      described_class.validate(described_class.generate('alice', 'https://example.com/f'))
      expect(Html2rss::Web::RequestContext.current.strategy).to be_nil

      described_class.validate(
        described_class.generate('alice', 'https://example.com/f', strategy: 'faraday')
      )
      expect(Html2rss::Web::RequestContext.current.strategy).to eq('faraday')
    end
  end

  describe 'wire compatibility' do
    # Minted by the pre-refactor Signer/Codec with secret "fixture-secret" at epoch 1_796_037_471 - 3_000_000_000.
    let(:secret) { 'fixture-secret' }
    let(:url) { 'https://example.com/feed' }
    let(:expires_at) { 4_796_037_471 }
    let(:fixtures) do
      {
        'some_strategy' => {
          signature: '130146d5e7ca11e23a269a99316050d60997cda40863cad607a812bc72c2de8b',
          encoded: 'eJwNiksOwyAMBe_idVQwEBy4TOUY9yMlSlSI1CrK3cvuzcw7YYd8wgEZeHmLwgBL36_W9pqN0S-v-6I32VbzUC09K-' \
                   'RAKVpPgXCA1t91W_Ve24ebPn9wDVC7RG8xxDIqCSOq8-xi4pQ8RjvaEm1KJIWDnaIX7kw8oZuFnLii0wzXHwXnLJw='
        },
        nil => {
          signature: '54f3bd7a4884fae52b5bf170d6d61cfafa0d71c3c76cb0da81329f242e3715be',
          encoded: 'eJwNyksKwzAMANG7aB3qv-X4NrIs0YJDA0mhEHL3eDfw5oId6gU_qEDjwwILjNnv89yPaoz8aduHvPi7GRXpkwVqxD' \
                   'XbgBHdvcAx9xQ1tI4US4lKknxLTR3annt2rKRkOzoOjJmb7VRc8Kv66CWgS03gfgCjnCcK'
        }
      }
    end

    it 'validates tokens minted before the refactor', :aggregate_failures do
      fixtures.each_value do |fixture|
        decoded = Html2rss::Web::FeedToken::Codec.decode(fixture[:encoded])

        expect(decoded.signature).to eq(fixture[:signature])
        expect(Html2rss::Web::FeedToken::Signer.validate_decoded(decoded, url, secret)).to eq(decoded)
      end
    end

    it 'regenerates byte-identical signatures and wire tokens', :aggregate_failures do
      allow(Time).to receive(:now).and_return(Time.at(expires_at - 3_000_000_000))

      fixtures.each do |strategy, fixture|
        token = Html2rss::Web::FeedToken::Signer.create(
          username: 'alice', url:, secret_key: secret, strategy:, expires_in: 3_000_000_000
        )

        expect(token.signature).to eq(fixture[:signature])
        expect(Html2rss::Web::FeedToken::Codec.encode(token)).to eq(fixture[:encoded])
      end
    end
  end
end
