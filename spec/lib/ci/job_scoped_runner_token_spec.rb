# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::JobScopedRunnerToken, feature_category: :continuous_integration do
  include DbKeyBaseHelpers

  let_it_be(:runner) { create(:ci_runner) }
  let_it_be(:runner_manager) { create(:ci_runner_manager, runner: runner) }
  let_it_be(:job) { create(:ci_build, :running, runner: runner, runner_manager: runner_manager) }

  describe '.encode', :freeze_time do
    subject(:token) { described_class.encode(job) }

    let(:payload) { JWT.decode(token.delete_prefix('gljsrt-'), nil, false).first }

    it 'signs the job and its runner into a prefixed token', :aggregate_failures do
      expect(token).to start_with('gljsrt-')
      expect(payload).to include(
        'sub' => job.id.to_s,
        'aud' => 'gitlab-runner-job-updates',
        'iss' => Settings.gitlab.host,
        'exp' => ::Ci::JobToken::Jwt.expire_time(job).to_i,
        'runner_id' => runner.id,
        'runner_manager_id' => runner_manager.id,
        'runner_token_sha' => Gitlab::CryptoHelper.sha256(runner.token)
      )
    end

    it 'carries the routing claims of the job token' do
      expect(payload).to include(::Ci::JobToken::Jwt.routable_payload(job).stringify_keys)
    end

    context 'with an instance token prefix' do
      before do
        stub_application_setting(instance_token_prefix: 'instanceprefix')
      end

      it 'prepends the instance prefix to a token that still decodes', :aggregate_failures do
        expect(token).to start_with('instanceprefix-gljsrt-')
        expect(described_class.decode(token).job).to eq(job)
      end
    end

    context 'when the instance token prefix contains a hyphen' do
      before do
        stub_application_setting(instance_token_prefix: 'my-org') # saved before the format validation was tightened
      end

      it 'prepends the instance prefix to a token that still decodes', :aggregate_failures do
        expect(token).to start_with('my-org-gljsrt-')
        expect(described_class.decode(token).job).to eq(job)
      end
    end
  end

  describe '.decode' do
    subject(:decoded) { described_class.decode(token) }

    let(:token) { described_class.encode(job) }

    it 'returns the token of the job and its runner', :aggregate_failures do
      expect(decoded.job).to eq(job)
      expect(decoded.runner_id).to eq(runner.id)
      expect(decoded).not_to be_expired
    end

    context 'when the token has expired' do
      before do
        token # signed before the examples move the clock past its expiry
      end

      it 'returns nil' do
        travel_to(::Ci::JobToken::Jwt.expire_time(job) + 2.minutes) do
          expect(decoded).to be_nil
        end
      end

      context 'without verifying expiration' do
        subject(:decoded) { described_class.decode(token, verify_expiration: false) }

        it 'returns the expired token of the job', :aggregate_failures do
          travel_to(::Ci::JobToken::Jwt.expire_time(job) + 2.minutes) do
            expect(decoded.job).to eq(job)
            expect(decoded).to be_expired
          end
        end
      end
    end

    context 'when db_key_base has been rotated since the token was signed' do
      let(:old_key) { Settings.db_key_base_keys.last }
      let!(:token) { described_class.encode(job) }

      it 'verifies the token with the previous key' do
        stub_db_key_base_keys(old_key, SecureRandom.hex(64))

        expect(decoded.job).to eq(job)
      end
    end

    context 'when db_key_base has been rotated and the previous key retired' do
      let(:current_key) { SecureRandom.hex(64) }

      let!(:token) do
        stub_db_key_base_keys(Settings.db_key_base_keys.last, current_key)
        described_class.encode(job)
      end

      it 'verifies a token signed after the rotation' do
        stub_db_key_base_keys(current_key)

        expect(decoded.job).to eq(job)
      end
    end

    context 'when the token is signed with the right key' do
      let(:claims) { JWT.decode(described_class.encode(job).delete_prefix('gljsrt-'), nil, false).first }
      let(:token) { "gljsrt-#{JWT.encode(claims.merge(override), described_class.send(:secrets).first, 'HS256')}" }

      context 'with another audience' do
        let(:override) { { 'aud' => 'another-audience' } }

        it { is_expected.to be_nil }
      end

      context 'with another issuer' do
        let(:override) { { 'iss' => 'other.example.com' } }

        it { is_expected.to be_nil }
      end
    end

    context 'when the token is signed with another key' do
      let(:token) do
        encoded = JWT.decode(described_class.encode(job).delete_prefix('gljsrt-'), nil, false).first

        "gljsrt-#{JWT.encode(encoded, SecureRandom.bytes(32), 'HS256')}"
      end

      it { is_expected.to be_nil }
    end

    context 'when the token is a CI job token JWT' do
      let(:token) { ::Ci::JobToken::Jwt.encode(job) }

      it { is_expected.to be_nil }
    end

    context 'when the token lacks the prefix' do
      let(:token) { described_class.encode(job).delete_prefix('gljsrt-') }

      it { is_expected.to be_nil }
    end

    context 'when the token is larger than a job token can be' do
      let(:token) { "#{described_class.encode(job)}#{'a' * described_class::MAX_TOKEN_BYTESIZE}" }

      it 'returns nil without verifying the token' do
        expect(JWT).not_to receive(:decode)

        expect(decoded).to be_nil
      end
    end
  end

  describe '.mark_required', :clean_gitlab_redis_shared_state, :freeze_time do
    let(:key) { "ci:job:#{job.id}:job_scoped_runner_token_required" }

    it 'keeps the mark for an hour after the token expires' do
      described_class.mark_required(job)

      ttl = Gitlab::Redis::SharedState.with { |redis| redis.ttl(key) }
      # Redis counts down on its own clock, which isn't frozen
      expect(ttl).to be_within(1).of((::Ci::JobToken::Jwt.expire_time(job) - Time.current) + 1.hour)
    end
  end
end
