# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::RunnerControllerToken, feature_category: :continuous_integration do
  let_it_be(:runner_controller) { create(:ci_runner_controller) }

  describe 'constants' do
    describe 'INACTIVE_AFTER' do
      subject { described_class::INACTIVE_AFTER }

      it { is_expected.to eq(1.hour) }
      it { is_expected.to be_frozen }
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:runner_controller).class_name('Ci::RunnerController') }
  end

  describe 'validations' do
    subject(:token) { build(:ci_runner_controller_token, runner_controller: runner_controller) }

    it { is_expected.to validate_length_of(:description).is_at_most(1024) }
  end

  describe 'token' do
    it 'uses TokenAuthenticatable' do
      expect(described_class.token_authenticatable_fields).to include(:token)
    end

    it 'has the correct token prefix' do
      token = create(:ci_runner_controller_token, runner_controller: runner_controller)

      expect(token.token).to start_with('glrct-')
    end

    describe 'routable format' do
      include ::TokenAuthenticatableMatchers

      let(:runner_controller_token) { create(:ci_runner_controller_token, runner_controller: runner_controller) }
      let(:expected_token_prefix) { described_class.token_prefix }

      subject(:token) { runner_controller_token.token }

      shared_examples 'a non-routable runner controller token' do
        let(:devise_token) { 'devise-token' }

        before do
          allow(Devise).to receive(:friendly_token).and_return(devise_token)
        end

        it_behaves_like 'a digested token' do
          let(:expected_token) { token }
          let(:expected_token_payload) { devise_token }
          let(:expected_token_digest) { runner_controller_token.token_digest }
        end
      end

      context 'when a cell ID is configured' do
        include_context 'with token authenticatable routable token context'

        it_behaves_like 'a digested routable token' do
          let(:expected_token) { token }
          let(:expected_random_bytes) { random_bytes }
          let(:expected_routing_payload) { 'c:1' }
          let(:expected_token_digest) { runner_controller_token.token_digest }
        end

        context 'when the routable_runner_controller_token feature flag is disabled' do
          before do
            stub_feature_flags(routable_runner_controller_token: false)
          end

          it_behaves_like 'a non-routable runner controller token'
        end

        context 'with an instance token prefix' do
          before do
            stub_application_setting(instance_token_prefix: 'instanceprefix')
          end

          it 'keeps the instance prefix in front of the token prefix', :aggregate_failures do
            expect(token).to start_with("instanceprefix-#{described_class::TOKEN_PREFIX}")
            expect(token).to be_a_routable_token.with_payload('c:1')
          end
        end
      end

      context 'when no cell ID is configured' do
        before do
          stub_config_cell({ enabled: false, id: nil })
        end

        it_behaves_like 'a non-routable runner controller token'
      end
    end
  end

  describe '.find_by_token with several db_key_base keys', :clean_gitlab_redis_shared_state do
    include DbKeyBaseHelpers

    let(:runner_controller_token) { create(:ci_runner_controller_token, runner_controller: runner_controller) }
    let(:token) { runner_controller_token.token }

    before do
      token
      stub_db_key_base_keys(Settings.db_key_base_keys.last, SecureRandom.hex(64))
    end

    it 'finds an active token digested with the previous key and rehashes it', :aggregate_failures do
      expect(described_class.active.find_by_token(token)).to eq(runner_controller_token)
      expect(runner_controller_token.reload.token_digest).to eq(Gitlab::CryptoHelper.sha256(token))
    end
  end

  describe 'callbacks' do
    it 'calls ensure_token before create' do
      token = build(:ci_runner_controller_token, runner_controller: runner_controller)

      expect(token).to receive(:ensure_token).and_call_original
      token.save!
    end
  end

  describe 'enums' do
    it { is_expected.to define_enum_for(:status).with_values(active: 0, revoked: 1) }
  end

  describe 'scopes' do
    describe '.active' do
      it 'returns only active tokens' do
        active_token = create(:ci_runner_controller_token, status: :active, runner_controller: runner_controller)
        revoked_token = create(:ci_runner_controller_token, status: :revoked, runner_controller: runner_controller)

        expect(described_class.active).to include(active_token)
        expect(described_class.active).not_to include(revoked_token)
      end
    end

    describe '.connected' do
      subject(:connected) { described_class.connected }

      let!(:recently_used) do
        create(:ci_runner_controller_token, :recently_used, runner_controller: runner_controller)
      end

      let!(:stale_token) do
        create(:ci_runner_controller_token, :not_recently_used, runner_controller: runner_controller)
      end

      let!(:never_used) do
        create(:ci_runner_controller_token, :unused, runner_controller: runner_controller)
      end

      let!(:revoked_recent) do
        create(:ci_runner_controller_token, :revoked, :recently_used, runner_controller: runner_controller)
      end

      it 'returns only active tokens used within INACTIVE_AFTER' do
        is_expected.to contain_exactly(recently_used)
      end
    end

    describe '.with_token_digests' do
      let_it_be(:token) { create(:ci_runner_controller_token, runner_controller: runner_controller) }
      let_it_be(:other_token) { create(:ci_runner_controller_token, runner_controller: runner_controller) }

      it 'returns the tokens with the given digests' do
        expect(described_class.with_token_digests([token.token_digest])).to contain_exactly(token)
      end

      it 'returns no tokens for an unknown digest' do
        expect(described_class.with_token_digests(['unknown'])).to be_empty
      end
    end
  end

  describe 'cached attributes', :clean_gitlab_redis_cache do
    subject(:token) { create(:ci_runner_controller_token, runner_controller: runner_controller) }

    describe 'last_used_at' do
      subject(:last_used_at) { token.last_used_at }

      it 'reads last_used_at from cache when available' do
        cached_time = Time.current.utc
        token.cache_attributes(last_used_at: cached_time)

        is_expected.to be_within(1.second).of(cached_time)
      end

      it 'falls back to database when cache is empty' do
        db_time = 2.days.ago
        token.update_columns(last_used_at: db_time)

        is_expected.to be_within(1.second).of(db_time)
      end
    end
  end

  describe '#revoke' do
    it 'sets the status to revoked' do
      token = create(:ci_runner_controller_token, status: :active, runner_controller: runner_controller)
      token.revoke!

      expect(token.status).to eq('revoked')
    end
  end
end
