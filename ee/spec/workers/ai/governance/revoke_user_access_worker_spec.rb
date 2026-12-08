# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::RevokeUserAccessWorker, feature_category: :ai_governance do
  include_context 'with stubbed revoke user access leaf services'

  let_it_be(:group) { create(:group) }
  let_it_be(:owner) { create(:user, owner_of: group) }
  let_it_be(:user) { create(:user, developer_of: group) }

  let(:params) do
    {
      'group_id' => group.id,
      'user_id' => user.id,
      'current_user_id' => owner.id,
      'credential_types' => %w[personal_access_token ssh_key],
      'session_id' => non_existing_record_id,
      'reason' => 'Agent used without approval'
    }
  end

  let(:worker) { described_class.new }

  subject(:perform) { worker.perform(params) }

  before do
    stub_licensed_features(group_level_compliance_dashboard: true)
  end

  it 'is deduplicated on its full arguments until executed' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
  end

  it 'retries only a few times, so the Owner hears of a failure soon' do
    expect(described_class.get_sidekiq_options['retry']).to eq(3)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [params] }
  end

  it 'runs the service with the loaded records' do
    expect_next_instance_of(
      Ai::Governance::RevokeUserAccessService,
      user, current_user: owner, group: group, credential_types: %w[personal_access_token ssh_key]
    ) do |service|
      expect(service).to receive(:execute).and_call_original
    end

    perform
  end

  it 'logs the result of each step' do
    expect(worker).to receive(:log_extra_metadata_on_done).with(:results, [
      { 'type' => 'personal_access_token', 'revoked_count' => 1, 'failed_count' => 0, 'succeeded' => true },
      { 'type' => 'ssh_key', 'revoked_count' => 1, 'failed_count' => 0, 'succeeded' => true },
      { 'type' => 'duo_session', 'revoked_count' => 1, 'failed_count' => 0, 'succeeded' => true }
    ])

    perform
  end

  context 'when a step fails' do
    let(:ssh_key_response) { leaf_response(0, 1, success: false) }

    it 'logs the result of each step, then raises so the job retries', :aggregate_failures do
      expect(worker).to receive(:log_extra_metadata_on_done).with(
        :results, include({ 'type' => 'ssh_key', 'revoked_count' => 0, 'failed_count' => 1, 'succeeded' => false })
      )

      expect { perform }.to raise_error(Ai::Governance::RevokeUserAccessService::RevokeIncompleteError)
    end
  end

  context 'when the current user is no longer an Owner of the group' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }

    before do
      params['current_user_id'] = maintainer.id
    end

    it 'logs the reason without raising and runs no step', :aggregate_failures do
      expect(worker).to receive(:log_extra_metadata_on_done).with(:error_reason, :forbidden)
      expect(worker).not_to receive(:log_extra_metadata_on_done).with(:results, anything)

      expect { perform }.not_to raise_error
      expect(Authn::PersonalAccessTokens::RevokeAllForUserService).not_to have_received(:new)
    end
  end

  context 'when the user is no longer a member of the group' do
    before do
      params['user_id'] = create(:user).id
    end

    it 'logs the reason without raising and runs no step', :aggregate_failures do
      expect(worker).to receive(:log_extra_metadata_on_done).with(:error_reason, :not_member)

      expect { perform }.not_to raise_error
      expect(Authn::PersonalAccessTokens::RevokeAllForUserService).not_to have_received(:new)
    end
  end

  %w[group_id user_id current_user_id].each do |key|
    context "when the #{key} record no longer exists" do
      before do
        params[key] = non_existing_record_id
      end

      it 'does nothing' do
        expect(Ai::Governance::RevokeUserAccessService).not_to receive(:new)

        perform
      end
    end
  end

  describe '.sidekiq_retries_exhausted' do
    let(:results) { [{ 'type' => 'ssh_key', 'revoked_count' => 0, 'failed_count' => 1, 'succeeded' => false }] }
    let(:exception) do
      Ai::Governance::RevokeUserAccessService::RevokeIncompleteError.new('Revoke failed for: ssh_key', results)
    end

    it 'tracks the exception with the ids, credential types and counts of the last attempt' do
      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        exception,
        group_id: group.id, user_id: user.id, credential_types: %w[personal_access_token ssh_key], results: results
      )

      described_class.sidekiq_retries_exhausted_block.call({ 'args' => [params] }, exception)
    end

    context 'when the job failed before any step ran' do
      let(:exception) { ActiveRecord::ConnectionTimeoutError.new }

      it 'tracks the exception without counts' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(exception, hash_including(results: nil))

        described_class.sidekiq_retries_exhausted_block.call({ 'args' => [params] }, exception)
      end
    end
  end
end
