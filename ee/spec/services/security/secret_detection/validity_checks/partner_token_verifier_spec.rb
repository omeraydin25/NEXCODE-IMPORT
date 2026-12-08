# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::ValidityChecks::PartnerTokenVerifier, feature_category: :secret_detection do
  let(:token_type) { 'test_partner_token' }
  let(:other_token_type) { 'other_partner_token' }
  let(:partner) { { rate_limit_key: :partner_test_api, enabled: true, enabled_targets: [] } }

  # Each raw value starts with the vendor's answer, so examples read as the outcome they expect.
  let(:vendor_answers) do
    {
      'active' => -> { instance_double(HTTParty::Response, code: 200) },
      'inactive' => -> { instance_double(HTTParty::Response, code: 401) },
      'rate-limited' => -> { instance_double(HTTParty::Response, code: 429) },
      'timeout' => -> { raise Net::ReadTimeout },
      'refused' => -> { raise Errno::ECONNREFUSED }
    }
  end

  let(:client_class) do
    stub_const('Security::SecretDetection::PartnerTokens::TestClient',
      Class.new(Security::SecretDetection::PartnerTokens::BaseClient) do
        def valid_format?(token_value)
          !token_value.start_with?('malformed')
        end

        def verify_partner_token(token_value)
          response = make_request('https://partner.example.com/verify', headers: { 'Authorization' => token_value })
          raise self.class::RateLimitError, 'rate limited' if response.code == 429

          token_response(response.code == 200 ? :active : :inactive)
        end
      end)
  end

  let(:rate_limit) { instance_double(Security::SecretDetection::ValidityChecks::VendorRateLimit, charge: nil) }

  subject(:verifier) { described_class.new(rate_limit: rate_limit) }

  before do
    stub_const('Security::SecretDetection::PartnerTokens::Registry::PARTNERS', {
      token_type => partner.merge(client_class: client_class),
      other_token_type => partner.merge(client_class: client_class, rate_limit_key: :partner_other_api)
    })

    allow(Integrations::Clients::HTTP).to receive(:get) do |_url, headers:, **|
      vendor_answers.fetch(headers['Authorization'].split('-value').first).call
    end
  end

  describe '.supported_token_type?' do
    it 'is true for a token type with an enabled partner' do
      expect(described_class.supported_token_type?(token_type)).to be(true)
    end

    it 'is false for a token type without one' do
      expect(described_class.supported_token_type?('gitlab_personal_access_token')).to be(false)
    end
  end

  describe '#verify' do
    it 'returns the vendor verdict per raw token' do
      expect(verifier.verify(token_type, %w[active-value inactive-value])).to eq(
        'active-value' => { status: 'active' },
        'inactive-value' => { status: 'inactive' }
      )
    end

    it 'calls the vendor with the 5s per-call timeout' do
      verifier.verify(token_type, %w[active-value])

      expect(Integrations::Clients::HTTP).to have_received(:get).with(anything, hash_including(timeout: 5.0))
    end

    it 'answers values the client would not send unknown, without a call or spending the cap', :aggregate_failures do
      malformed = Array.new(described_class::MAX_VENDOR_CALLS) { |i| "malformed-#{i}" }

      result = verifier.verify(token_type, [*malformed, 'active-value'])

      expect(result.values_at(*malformed)).to all(eq(status: 'unknown'))
      expect(result['active-value']).to eq(status: 'active')
      expect(Integrations::Clients::HTTP).to have_received(:get).once
    end

    it 'answers unknown when the client returns no clear verdict' do
      allow_next_instance_of(client_class) do |client|
        allow(client).to receive(:verify_token)
          .and_return(Security::SecretDetection::PartnerTokens::BaseClient::TokenStatus.new(status: :revoked))
      end

      expect(verifier.verify(token_type, %w[active-value])).to eq('active-value' => { status: 'unknown' })
    end

    it 'answers unsupported when the partner client class is missing' do
      allow(Security::SecretDetection::PartnerTokens::Registry).to receive(:client_for).and_return(nil)

      expect(verifier.verify(token_type, %w[active-value])).to eq('active-value' => { error: 'unsupported_token_type' })
    end

    context 'with excluded vendors' do
      before do
        stub_const('Security::SecretDetection::PartnerTokens::Registry::PARTNERS', {
          'excluded_token' => partner.merge(client_class: client_class, rate_limit_key: rate_limit_key)
        })
      end

      where(:rate_limit_key) { %i[partner_github_api partner_gcp_api] }

      with_them do
        it 'answers excluded_token_type without building a client', :aggregate_failures do
          expect(client_class).not_to receive(:new)

          expect(verifier.verify('excluded_token', %w[active-value]))
            .to eq('active-value' => { error: 'excluded_token_type' })
        end
      end
    end

    context 'when the vendor times out or cannot be reached' do
      it 'answers verification_failed and keeps verifying the other tokens' do
        expect(verifier.verify(token_type, %w[timeout-value refused-value active-value])).to eq(
          'timeout-value' => { error: 'verification_failed' },
          'refused-value' => { error: 'verification_failed' },
          'active-value' => { status: 'active' }
        )
      end
    end

    context 'when the client raises an unexpected error' do
      let(:error) { NoMethodError.new('undefined method') }

      before do
        allow_next_instance_of(client_class) do |client|
          allow(client).to receive(:verify_partner_token).and_raise(error)
        end
      end

      it 'answers verification_failed and tracks the error', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, client_class: 'Security::SecretDetection::PartnerTokens::TestClient')

        expect(verifier.verify(token_type, %w[active-value])).to eq('active-value' => { error: 'verification_failed' })
      end
    end

    context 'when the vendor answers 429' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:period_for).with(:partner_test_api).and_return(1.hour)
      end

      it 'answers rate_limited and does not call that vendor again in the request', :aggregate_failures do
        expect(verifier.verify(token_type, %w[rate-limited-value active-value])).to eq(
          'rate-limited-value' => { error: 'rate_limited', retry_after: 3600 },
          'active-value' => { error: 'rate_limited', retry_after: 3600 }
        )
        expect(verifier.verify(other_token_type, %w[active-value])).to eq('active-value' => { status: 'active' })
        expect(Integrations::Clients::HTTP).to have_received(:get).twice
      end

      it "answers the vendor's other token types rate_limited without a call", :aggregate_failures do
        stub_const('Security::SecretDetection::PartnerTokens::Registry::PARTNERS', {
          token_type => partner.merge(client_class: client_class),
          'same_vendor_token' => partner.merge(client_class: client_class)
        })

        verifier.verify(token_type, %w[rate-limited-value])

        expect(verifier.verify('same_vendor_token', %w[active-value]))
          .to eq('active-value' => { error: 'rate_limited', retry_after: 3600 })
        expect(Integrations::Clients::HTTP).to have_received(:get).once
      end
    end

    context 'when a vendor rate limit blocks the call' do
      before do
        allow(rate_limit).to receive(:charge).with(:partner_test_api).and_return(30)
      end

      it 'answers rate_limited with its retry_after, without a call or spending the cap', :aggregate_failures do
        raw_tokens = Array.new(described_class::MAX_VENDOR_CALLS) { |i| "active-value-#{i}" }

        expect(verifier.verify(token_type, raw_tokens).values).to all(eq(error: 'rate_limited', retry_after: 30))
        expect(verifier.verify(other_token_type, raw_tokens).values).to all(eq(status: 'active'))
        expect(Integrations::Clients::HTTP).to have_received(:get).exactly(described_class::MAX_VENDOR_CALLS).times
      end

      it 'checks the limit once per vendor in the request' do
        verifier.verify(token_type, %w[active-value-1 active-value-2])

        expect(rate_limit).to have_received(:charge).once
      end
    end

    it 'charges the vendor rate limits only for tokens it sends' do
      raw_tokens = Array.new(described_class::MAX_VENDOR_CALLS + 1) { |i| "active-value-#{i}" }

      verifier.verify(token_type, ['malformed-value', *raw_tokens])

      expect(rate_limit).to have_received(:charge).with(:partner_test_api)
        .exactly(described_class::MAX_VENDOR_CALLS).times
    end

    describe 'per-request vendor call cap' do
      let(:raw_tokens) { Array.new(described_class::MAX_VENDOR_CALLS + 1) { |i| "active-value-#{i}" } }

      it 'answers partner_call_cap_reached past 5 calls, across token types', :aggregate_failures do
        first = verifier.verify(token_type, raw_tokens.first(3))
        rest = verifier.verify(other_token_type, raw_tokens.drop(3))

        expect(first.values + rest.values.first(2)).to all(eq(status: 'active'))
        expect(rest[raw_tokens.last]).to eq(error: 'partner_call_cap_reached')
        expect(Integrations::Clients::HTTP).to have_received(:get).exactly(5).times
      end

      it 'counts a failed call toward the cap' do
        result = verifier.verify(token_type, ['timeout-value', *raw_tokens.drop(1)])

        expect(result[raw_tokens.last]).to eq(error: 'partner_call_cap_reached')
      end
    end

    describe 'per-request vendor time budget' do
      before do
        # Each call reads the clock once before and once after. The first two calls take 6s each.
        allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(0.0, 6.0, 6.0, 12.0)
      end

      it 'finishes the call under way and answers partner_call_cap_reached once 10s are spent', :aggregate_failures do
        result = verifier.verify(token_type, %w[active-value inactive-value timeout-value])

        expect(result).to eq(
          'active-value' => { status: 'active' },
          'inactive-value' => { status: 'inactive' },
          'timeout-value' => { error: 'partner_call_cap_reached' }
        )
        expect(Integrations::Clients::HTTP).to have_received(:get).twice
      end
    end
  end
end
