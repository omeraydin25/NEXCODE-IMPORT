# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::TokenExchange::CiIdToken, feature_category: :system_access do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:build) { create(:ci_build, :running, pipeline: pipeline, project: project, user: user) }

  let_it_be(:signing_key) { OpenSSL::PKey::RSA.generate(2048) }

  let(:exchange_audience) { "#{Gitlab.config.gitlab.url}/api/v4/token_exchange" }
  let(:valid_token) { Gitlab::Ci::JwtV2.for_build(build, aud: exchange_audience) }
  let(:token) { valid_token }

  before do
    stub_application_setting(ci_jwt_signing_key: signing_key.to_s)
  end

  def reencode(payload, key: signing_key)
    JWT.encode(payload, key, 'RS256', { kid: key.public_key.to_jwk[:kid] })
  end

  # @note ruby-jwt refuses to encode a claim of the wrong type, such as a string `iat`.
  def hand_signed(payload)
    header = { alg: 'RS256', kid: signing_key.public_key.to_jwk[:kid] }
    signing_input = [header, payload].map { |part| Base64.urlsafe_encode64(part.to_json, padding: false) }.join('.')

    "#{signing_input}.#{Base64.urlsafe_encode64(signing_key.sign('SHA256', signing_input), padding: false)}"
  end

  def unsigned_jwt(payload_json)
    header = Base64.urlsafe_encode64({ alg: 'none' }.to_json, padding: false)

    "#{header}.#{Base64.urlsafe_encode64(payload_json, padding: false)}."
  end

  def decoded_payload
    JWT.decode(valid_token, nil, false).first
  end

  describe '.audience' do
    it 'is the token exchange URL' do
      expect(described_class.audience).to eq(exchange_audience)
    end
  end

  describe '.candidate_audiences' do
    it 'returns the audience of a JWT whose aud is the exchange' do
      expect(described_class.candidate_audiences(token)).to eq([exchange_audience])
    end

    it 'returns every audience when any is the exchange, so .from_jwt can reject it' do
      multi = reencode(decoded_payload.merge('aud' => [exchange_audience, 'other']))

      expect(described_class.candidate_audiences(multi)).to match_array([exchange_audience, 'other'])
    end

    it 'returns none for an ID token issued for another relying party' do
      expect(described_class.candidate_audiences(Gitlab::Ci::JwtV2.for_build(build, aud: 'https://vault.example.com')))
        .to be_empty
    end

    it 'returns none for a prefixed job token' do
      expect(described_class.candidate_audiences(build.token)).to be_empty
    end

    it 'returns none for a value over the verifier size limit, without decoding it' do
      oversized = reencode(decoded_payload.merge('padding' => 'a' * 9000))

      expect(JWT).not_to receive(:decode)
      expect(described_class.candidate_audiences(oversized)).to be_empty
    end

    it 'returns none for a JWT whose payload is not an object' do
      non_object = %w[[] 1 true null].map { |json| unsigned_jwt(json) }

      expect(non_object.map { |token| described_class.candidate_audiences(token) }).to all(be_empty)
    end

    it 'returns none for a JWT whose header is not an object' do
      non_object = %w[[1] 7 null true].map do |header|
        "#{Base64.urlsafe_encode64(header, padding: false)}.#{valid_token.split('.')[1]}.signature"
      end

      expect(non_object.map { |token| described_class.candidate_audiences(token) }).to all(be_empty)
    end

    it 'returns none when decoding raises an ArgumentError' do
      allow(JWT).to receive(:decode).and_raise(ArgumentError, 'invalid base64 length')

      expect(described_class.candidate_audiences(valid_token)).to be_empty
    end

    it 'returns none for a value that is not a JWT' do
      expect(described_class.candidate_audiences('glpat-not-a-jwt')).to be_empty
      expect(described_class.candidate_audiences(nil)).to be_empty
    end
  end

  describe '.from_jwt' do
    subject(:id_token) { described_class.from_jwt(token) }

    it 'returns the verified token', :aggregate_failures do
      expect(id_token.jti).to eq(decoded_payload['jti'])
      expect(id_token.user_id).to eq(user.id)
      expect(id_token.issued_at).to eq(Time.zone.at(decoded_payload['iat']))
      expect(id_token.expires_at).to eq(Time.zone.at(decoded_payload['exp']))
      expect(id_token.job_claims).to eq(
        project_id: project.id,
        git_commit_sha: build.sha,
        pipeline_id: pipeline.id,
        job_id: build.id
      )
      expect(id_token.target_audience).to be_nil
    end

    context 'when the token names a target audience' do
      let(:valid_token) do
        Gitlab::Ci::JwtV2.for_build(build, aud: exchange_audience, target_audience: 'gitlab-artifact-registry')
      end

      it 'returns it' do
        expect(id_token.target_audience).to eq('gitlab-artifact-registry')
      end
    end

    context 'when the target audience is not a string' do
      let(:token) { reencode(decoded_payload.merge('target_audience' => %w[gitlab-artifact-registry])) }

      it { is_expected.to be_nil }
    end

    context 'when the target audience is empty' do
      let(:token) { reencode(decoded_payload.merge('target_audience' => '')) }

      it { is_expected.to be_nil }
    end

    context 'when the token has expired' do
      let(:token) { reencode(decoded_payload.merge('exp' => 1.minute.ago.to_i)) }

      it { is_expected.to be_nil }
    end

    context 'when the issuer is not the CI ID token issuer' do
      let(:token) { reencode(decoded_payload.merge('iss' => 'https://attacker.example.com')) }

      it { is_expected.to be_nil }
    end

    context 'when the token is signed with another key' do
      let(:token) { reencode(decoded_payload, key: OpenSSL::PKey::RSA.generate(2048)) }

      it { is_expected.to be_nil }
    end

    context 'when the token names another relying party as well' do
      let(:token) { reencode(decoded_payload.merge('aud' => [exchange_audience, 'https://vault.example.com'])) }

      it { is_expected.to be_nil }
    end

    context 'when a build metadata claim is missing' do
      let(:token) { reencode(decoded_payload.except('job_id')) }

      it { is_expected.to be_nil }
    end

    context 'when a build metadata claim is malformed' do
      let(:token) { reencode(decoded_payload.merge('pipeline_id' => 'not-a-number')) }

      it { is_expected.to be_nil }
    end

    context 'when the jti is not a string' do
      let(:token) { reencode(decoded_payload.merge('jti' => 42)) }

      it { is_expected.to be_nil }
    end

    context 'when the jti is blank' do
      let(:token) { reencode(decoded_payload.merge('jti' => '')) }

      it { is_expected.to be_nil }
    end

    context 'when the iat is missing' do
      let(:token) { reencode(decoded_payload.except('iat')) }

      it { is_expected.to be_nil }
    end

    context 'when the iat is not a number' do
      let(:token) { hand_signed(decoded_payload.merge('iat' => 'yesterday')) }

      it 'rejects the token, where the same signing of the valid payload passes', :aggregate_failures do
        expect(described_class.from_jwt(hand_signed(decoded_payload))).not_to be_nil
        expect(id_token).to be_nil
      end
    end

    context 'when the token has no user' do
      let(:token) { reencode(decoded_payload.merge('user_id' => '')) }

      it { is_expected.to be_nil }
    end

    context 'when the token was issued for another relying party' do
      let(:token) { reencode(decoded_payload.merge('aud' => 'https://vault.example.com')) }

      it { is_expected.to be_nil }
    end

    context 'when the token names the target service rather than the exchange' do
      let(:token) { reencode(decoded_payload.merge('aud' => 'gitlab-artifact-registry')) }

      it { is_expected.to be_nil }
    end

    context 'when the value is not a JWT' do
      let(:token) { 'not-a-jwt' }

      it { is_expected.to be_nil }
    end

    context 'when the CI JWT signing key cannot be read' do
      let!(:signed_token) { valid_token }

      before do
        stub_application_setting(ci_jwt_signing_key: 'not a key')
      end

      it 'rejects the token rather than raising', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(OpenSSL::PKey::RSAError))

        expect(described_class.from_jwt(signed_token)).to be_nil
      end
    end

    context 'when the instance has no CI JWT signing key' do
      let!(:unverifiable_token) { reencode(decoded_payload, key: OpenSSL::PKey::RSA.generate(2048)) }

      before do
        stub_application_setting(ci_jwt_signing_key: nil)
      end

      it 'rejects the token rather than raising' do
        expect(described_class.from_jwt(unverifiable_token)).to be_nil
      end
    end
  end

  describe '#too_old?', :freeze_time do
    subject(:id_token) { described_class.from_jwt(reencode(decoded_payload.merge('iat' => issued_at.to_i))) }

    context 'when the token is exactly the maximum age old' do
      let(:issued_at) { described_class::MAX_AGE.ago }

      it { is_expected.not_to be_too_old }

      it 'reports its age in whole seconds' do
        expect(id_token.age).to eq(described_class::MAX_AGE.to_i)
      end
    end

    context 'when the token is a second older than the maximum age' do
      let(:issued_at) { (described_class::MAX_AGE + 1.second).ago }

      it { is_expected.to be_too_old }
    end
  end
end
