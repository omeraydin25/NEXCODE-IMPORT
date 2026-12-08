# frozen_string_literal: true

require 'spec_helper'

# Each organization job carries a deduplication lock, which has to be cleared
# between examples.
RSpec.describe Govern::PolicyEngine::SettingsDriftCheckWorker, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }

  let(:organization_worker) { Govern::PolicyEngine::OrganizationSettingsDriftCheckWorker }

  subject(:worker) { described_class.new }

  include_context 'with the policy store experiment active'

  def enqueued_args
    organization_worker.jobs.map { |job| job['args'] }
  end

  it_behaves_like 'an idempotent worker'

  # Whether an organization has a drift-check policy, or opted in, is the
  # organization job's call: a root group can opt in without its organization.
  it 'enqueues one run per organization, carrying its context', :aggregate_failures do
    worker.perform

    expect(enqueued_args).to match_array(::Organizations::Organization.ids.map { |id| [id] })
    expect(organization_worker.jobs.pluck('meta.organization_id'))
      .to include(organization.id, other_organization.id)
  end

  it 'enqueues every organization once across batches' do
    stub_const('Govern::PolicyEngine::SettingsDriftCheckWorker::ORGANIZATION_BATCH', 1)

    worker.perform

    expect(enqueued_args).to match_array(::Organizations::Organization.ids.map { |id| [id] })
  end

  it 'enqueues only the organizations the feature flag is enabled for, skipping a batch without one' do
    stub_const('Govern::PolicyEngine::SettingsDriftCheckWorker::ORGANIZATION_BATCH', 1)
    stub_feature_flags(policy_store_settings_drift_check: organization)

    worker.perform

    expect(enqueued_args).to contain_exactly([organization.id])
  end

  it 'holds the full-run lease of each organization it enqueues', :clean_gitlab_redis_shared_state do
    stub_feature_flags(policy_store_settings_drift_check: organization)

    worker.perform

    expect(organization_worker.full_run_lease(organization.id).exists?).to be(true)
    expect(organization_worker.full_run_lease(other_organization.id).exists?).to be(false)
  end

  it 'enqueues only the organizations the experiment is available to' do
    stub_feature_flags(security_policies_v2: organization)

    worker.perform

    expect(enqueued_args).to contain_exactly([organization.id])
  end

  it 'releases the leases it took when the enqueue fails', :clean_gitlab_redis_shared_state do
    allow(organization_worker).to receive(:bulk_perform_async_with_contexts).and_raise(Redis::ConnectionError)

    expect { worker.perform }.to raise_error(Redis::ConnectionError)

    expect(organization_worker.full_run_lease(organization.id).exists?).to be(false)
  end

  context 'when the experiment is off for the whole instance' do
    using RSpec::Parameterized::TableSyntax

    where(:setting_enabled, :licensed) do
      false | true
      true  | false
    end

    with_them do
      before do
        stub_application_setting(policy_store_experiment_enabled: setting_enabled)
        stub_licensed_features(security_orchestration_policies: licensed)
      end

      it 'enqueues nothing and does not walk the organizations', :aggregate_failures do
        queries = ActiveRecord::QueryRecorder.new { worker.perform }

        expect(queries.log).not_to include(a_string_matching(/FROM "organizations"/))
        expect(enqueued_args).to be_empty
      end
    end
  end
end
