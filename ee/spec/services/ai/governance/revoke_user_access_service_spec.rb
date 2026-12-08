# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::RevokeUserAccessService, feature_category: :ai_governance do
  include_context 'with stubbed revoke user access leaf services'

  let_it_be(:group) { create(:group) }
  let_it_be(:owner) { create(:user, owner_of: group) }
  let_it_be(:user) { create(:user, developer_of: group) }

  let(:current_user) { owner }
  let(:credential_types) { %w[oauth_token personal_access_token ssh_key] }

  let(:service) do
    described_class.new(user, current_user: current_user, group: group, credential_types: credential_types)
  end

  subject(:execute) { service.execute }

  before do
    stub_licensed_features(group_level_compliance_dashboard: true)
  end

  shared_examples 'a denied revoke that runs no step' do |reason|
    it 'returns an error and runs no step', :aggregate_failures do
      expect(execute).to be_error
      expect(execute.reason).to eq(reason)

      expect(Authn::OauthAccessTokens::RevokeAllForUserService).not_to have_received(:new)
      expect(Authn::PersonalAccessTokens::RevokeAllForUserService).not_to have_received(:new)
      expect(Keys::RevokeAllAuthForUserService).not_to have_received(:new)
      expect(Ai::Governance::StopUserDuoSessionsService).not_to have_received(:new)
    end
  end

  def result(type, revoked, failed = 0, succeeded: true)
    { 'type' => type, 'revoked_count' => revoked, 'failed_count' => failed, 'succeeded' => succeeded }
  end

  it 'revokes each credential type and stops Duo sessions in the group', :aggregate_failures do
    expect(execute).to be_success
    expect(execute.payload[:results]).to eq([
      result('oauth_token', 2),
      result('personal_access_token', 1),
      result('ssh_key', 1),
      result('duo_session', 1)
    ])

    expect(Authn::OauthAccessTokens::RevokeAllForUserService).to have_received(:new).with(user, current_user: owner)
    expect(oauth_service).to have_received(:execute).with(runtime_limiter: instance_of(Gitlab::Metrics::RuntimeLimiter))
    expect(Authn::PersonalAccessTokens::RevokeAllForUserService).to have_received(:new).with(user, current_user: owner)
    expect(Keys::RevokeAllAuthForUserService).to have_received(:new).with(user: user, current_user: owner)
    expect(Ai::Governance::StopUserDuoSessionsService).to have_received(:new).with(user: user, group: group)
  end

  context 'when the current user is not an Owner of the group' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }

    let(:current_user) { maintainer }

    it_behaves_like 'a denied revoke that runs no step', :forbidden
  end

  context 'when the compliance dashboard license is off' do
    before do
      stub_licensed_features(group_level_compliance_dashboard: false)
    end

    it_behaves_like 'a denied revoke that runs no step', :forbidden
  end

  context 'when the user is not a member of the group' do
    let(:user) { create(:user) }

    it_behaves_like 'a denied revoke that runs no step', :not_member
  end

  context 'when the user is an admin' do
    let(:user) { create(:admin, developer_of: group) }

    it_behaves_like 'a denied revoke that runs no step', :instance_wide_user
  end

  context 'with some credential types' do
    let(:credential_types) { %w[ssh_key mcp_connector all] }

    it 'runs only the known types it was given, and always stops Duo sessions', :aggregate_failures do
      expect(execute.payload[:results].pluck('type')).to eq(%w[ssh_key duo_session])
      expect(Authn::OauthAccessTokens::RevokeAllForUserService).not_to have_received(:new)
      expect(Authn::PersonalAccessTokens::RevokeAllForUserService).not_to have_received(:new)
    end
  end

  context 'when a step raises' do
    before do
      allow(personal_access_token_service).to receive(:execute).and_raise(StandardError, 'boom')
    end

    it 'tracks the error, runs the other steps, then raises', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        instance_of(StandardError), user_id: user.id, group_id: group.id, credential_type: 'personal_access_token'
      )

      expect { execute }.to raise_error(described_class::RevokeIncompleteError, /personal_access_token/) do |error|
        expect(error.results).to include(
          result('personal_access_token', 0, succeeded: false), result('ssh_key', 1), result('duo_session', 1)
        )
      end
    end
  end

  context 'when the OAuth revoke stops at the time limit' do
    let(:oauth_response) do
      ServiceResponse.success(payload: { revoked_count: 2, failed_count: 0, state: { 'sweep' => 0 } })
    end

    it 'keeps its count and raises, so the retry revokes the rest', :aggregate_failures do
      expect { execute }.to raise_error(described_class::RevokeIncompleteError, /oauth_token/) do |error|
        expect(error.results).to include(result('oauth_token', 2, succeeded: false), result('ssh_key', 1))
      end
    end
  end

  context 'when a step returns an error' do
    let(:ssh_key_response) { leaf_response(1, 2, success: false) }

    it 'keeps its counts and raises', :aggregate_failures do
      expect { execute }.to raise_error(described_class::RevokeIncompleteError, 'Revoke failed for: ssh_key') do |error|
        expect(error.results).to include(result('ssh_key', 1, 2, succeeded: false), result('duo_session', 1))
      end
    end
  end

  context 'when a step succeeds with failed credentials' do
    let(:duo_session_response) { leaf_response(1, 1) }

    it 'raises' do
      expect { execute }.to raise_error(described_class::RevokeIncompleteError, 'Revoke failed for: duo_session')
    end
  end
end
