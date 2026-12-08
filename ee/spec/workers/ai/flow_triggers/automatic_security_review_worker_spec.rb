# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::AutomaticSecurityReviewWorker, :clean_gitlab_redis_shared_state,
  feature_category: :static_application_security_testing do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:author) { create(:user, developer_of: project) }
  let_it_be(:security_reviewer, freeze: false) { create(:user, :service_account) }
  let_it_be_with_reload(:merge_request) do
    create(:merge_request, source_project: project, author: author, reviewers: [security_reviewer])
  end

  let(:flow_trigger) { instance_double(::Ai::FlowTrigger, service_account_id: security_reviewer.id) }
  let(:run_service) { instance_double(::Ai::FlowTriggers::RunService, execute: ServiceResponse.success) }

  subject(:perform) { described_class.new.perform(merge_request.id) }

  before do
    stub_licensed_features(security_scan_profiles: true)
    stub_application_setting(instance_level_ai_beta_features_enabled: true)
    allow(Ai::Catalog::FoundationalFlows::EnabledFlowsClient).to receive(:enabled?)
      .with('bl_security').and_return(true)
    profile = create(:security_scan_profile, namespace: project.root_ancestor, scan_type: :business_logic,
      projects: [project])
    create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :merge_request_pipeline,
      configuration_values: { post_review_threads: true })
    allow(::Gitlab::Duo::SecurityReview::Automatic).to receive_messages(trigger_for: flow_trigger, permitted?: true)
    allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [merge_request.id] }

    it 'runs the flow once' do
      perform_idempotent_work

      expect(run_service).to have_received(:execute).once
    end
  end

  it 'does not defer on database health signals' do
    expect(described_class.defer_on_database_health_signal?).to be(false)
  end

  it 'runs the flow as the author with no parent workflow', :aggregate_failures do
    perform

    expect(::Ai::FlowTriggers::RunService).to have_received(:new).with(
      project: project, current_user: author, resource: merge_request, flow_trigger: flow_trigger
    )
    expect(run_service).to have_received(:execute).with(
      { input: merge_request.iid.to_s, event: :assign_reviewer, triggered_by_username: author.username }
    )
  end

  describe 'run lease' do
    let(:perform_again) { described_class.new.perform(merge_request.id) }

    it 'does not run the flow again for the same head commit' do
      perform
      perform_again

      expect(run_service).to have_received(:execute).once
    end

    it 'runs the flow again for a new head commit' do
      perform
      allow_next_found_instance_of(MergeRequest) do |found|
        allow(found).to receive(:diff_head_sha).and_return('0' * 40)
      end
      perform_again

      expect(run_service).to have_received(:execute).twice
    end

    it 'runs the flow again on retry when the run raised' do
      calls = 0
      allow(run_service).to receive(:execute) do
        calls += 1
        raise 'run failed' if calls == 1

        ServiceResponse.success
      end

      expect { perform }.to raise_error(RuntimeError, 'run failed')
      perform_again

      expect(run_service).to have_received(:execute).twice
    end

    it 'runs the flow again when the run returned an error' do
      allow(run_service).to receive(:execute)
        .and_return(ServiceResponse.error(message: 'run failed'), ServiceResponse.success)

      perform
      perform_again

      expect(run_service).to have_received(:execute).twice
    end
  end

  shared_examples 'does not run the flow' do
    it 'does not run it' do
      perform

      expect(::Ai::FlowTriggers::RunService).not_to have_received(:new)
    end
  end

  context 'when the merge request no longer exists' do
    subject(:perform) { described_class.new.perform(non_existing_record_id) }

    it_behaves_like 'does not run the flow'
  end

  context 'when the merge request was closed before the job ran' do
    before do
      merge_request.close!
    end

    it_behaves_like 'does not run the flow'
  end

  context 'when the merge request became a draft before the job ran' do
    before do
      merge_request.update!(title: 'Draft: a merge request')
    end

    it_behaves_like 'does not run the flow'
  end

  context 'when the flow service account was removed as a reviewer' do
    before do
      merge_request.update!(reviewers: [])
    end

    it_behaves_like 'does not run the flow'
  end

  context 'when the project no longer has a Security Review Flow trigger' do
    let(:flow_trigger) { nil }

    it_behaves_like 'does not run the flow'
  end

  context 'when the author can no longer run the flow' do
    before do
      allow(::Gitlab::Duo::SecurityReview::Automatic).to receive(:permitted?).and_return(false)
    end

    it_behaves_like 'does not run the flow'
  end

  context 'when the Business Logic scan profile was detached' do
    before do
      Security::ScanProfileProject.by_project_id(project.id).delete_all
    end

    it_behaves_like 'does not run the flow'
  end
end
