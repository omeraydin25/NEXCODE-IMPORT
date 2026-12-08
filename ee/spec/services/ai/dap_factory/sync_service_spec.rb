# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::SyncService, :aggregate_failures, :use_clean_rails_memory_store_caching,
  :clean_gitlab_redis_shared_state, feature_category: :dap_triggers do
  include Ai::Catalog::TestHelpers
  include ExclusiveLeaseHelpers

  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, :small_repo, group: group) }
  let_it_be(:organization) { project.organization }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

  let_it_be(:triage_flow) { create(:ai_catalog_item, :flow, :public, organization: organization) }
  let_it_be(:plan_flow) { create(:ai_catalog_item, :flow, :public, organization: organization) }
  let_it_be(:build_flow) { create(:ai_catalog_item, :flow, :public, organization: organization) }
  let_it_be(:developer_flow) do
    create(:ai_catalog_item, :flow, :public, organization: organization, foundational_flow_reference: 'developer/v1')
  end

  let_it_be(:consumers) do
    [triage_flow, plan_flow, build_flow, developer_flow].index_with do |item|
      create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)
    end
  end

  let(:current_user) { maintainer }
  let(:path) { Gitlab::Ai::DapFactory::Configuration::PATH }
  let(:head_sha) { project.commit.id }
  let(:work_item_event) { Ai::FlowTrigger::EVENT_TYPES[:work_item] }

  let(:stages) do
    {
      'triage' => { 'start' => 'automated', 'flow' => triage_flow.id, 'exit' => 'automated' },
      'plan' => { 'start' => 'automated', 'flow' => plan_flow.id, 'exit' => 'automated' },
      'build' => { 'start' => 'automated', 'flow' => build_flow.id, 'exit' => 'automated',
                   'mark_merge_requests_ready' => true },
      'review' => { 'start' => 'automated', 'flow' => 'developer/v1', 'exit' => 'manual' }
    }
  end

  let(:document) do
    {
      'factory' => 'test',
      'status' => {
        'triage' => 'Start', 'plan' => 'Planning breakdown', 'build' => 'In dev', 'review' => 'In review',
        'ship' => 'Done'
      },
      'stages' => stages
    }
  end

  let(:content) { document.to_yaml }
  let(:managed_triggers) { project.ai_flow_triggers.factory_managed.index_by(&:factory_stage) }

  before_all do
    ['Start', 'Planning breakdown', 'In dev', 'In review', 'Done'].each do |name|
      create(:work_item_custom_status, namespace: group, name: name)
    end
  end

  before do
    stub_ee_application_setting(duo_features_enabled: true, instance_level_ai_beta_features_enabled: true)
    allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    Ai::Setting.for_organization(organization).update!(duo_core_features_enabled: true)
    stub_validate_config_service
    stub_file(content)
  end

  def stub_file(content)
    blob = content && instance_double(Blob, data: content)
    allow(project.repository).to receive(:blob_at).with(head_sha, path, limit: described_class::READ_LIMIT)
      .and_return(blob)
  end

  def sync
    described_class.new(project: project, current_user: current_user).execute
  end

  def create_trigger(description:, stage: nil)
    create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumers[build_flow],
      description: description, factory_stage: stage)
  end

  def status_changed_filter(status)
    rules = [
      { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
      { 'field' => 'status.name', 'operator' => 'in', 'value' => [status] },
      { 'field' => 'software_factory_enabled', 'operator' => 'in', 'value' => [true] }
    ]

    { 'work_item' => { 'match' => 'all', 'rules' => rules } }
  end

  def requested_changes_filter
    rules = [
      { 'field' => 'action', 'operator' => 'in', 'value' => ['requested_changes'] },
      { 'field' => 'created_by_flow', 'operator' => 'in', 'value' => [true] },
      { 'field' => 'draft', 'operator' => 'in', 'value' => [false] }
    ]

    { 'merge_request' => { 'match' => 'all', 'rules' => rules } }
  end

  describe '#execute' do
    it 'creates a managed trigger for each stage that starts a flow' do
      result = sync

      expect(result).to be_success
      expect(result.payload).to have_attributes(status: 'synced', commit_sha: head_sha, errors: [])
      expect(result.payload.summary).to include('created' => %w[triage plan build review], 'failed' => [])
      expect(Ai::DapFactory::SyncResult.for(project)).to have_attributes(status: 'synced', commit_sha: head_sha)

      expect(managed_triggers.keys).to contain_exactly('triage', 'plan', 'build', 'review')
      expect(managed_triggers['triage']).to have_attributes(
        description: 'Software Factory: triage',
        event_types: [work_item_event],
        filter: status_changed_filter('Start'),
        ai_catalog_item_consumer_id: consumers[triage_flow].id,
        status_on_finish: 'Planning breakdown',
        ready_merge_requests_on_finish: false,
        active: true
      )
      expect(managed_triggers['plan']).to have_attributes(
        filter: status_changed_filter('Planning breakdown'),
        ai_catalog_item_consumer_id: consumers[plan_flow].id
      )
      expect(managed_triggers['build']).to have_attributes(
        filter: status_changed_filter('In dev'),
        ai_catalog_item_consumer_id: consumers[build_flow].id,
        status_on_finish: 'In review',
        ready_merge_requests_on_finish: true
      )
      expect(managed_triggers['review']).to have_attributes(
        description: 'Software Factory: review loop',
        event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
        filter: requested_changes_filter,
        ai_catalog_item_consumer_id: consumers[developer_flow].id,
        status_on_finish: nil
      )
    end

    # The rules are what keep the loop off merge requests the factory does not own, so Sync has to put
    # them back rather than leave a trigger that fires on everything.
    it 'restores the review loop safety rules when they were removed from the trigger by hand' do
      sync
      review = managed_triggers['review']
      review.update!(filter: { 'merge_request' => { 'match' => 'all', 'rules' => [
        { 'field' => 'action', 'operator' => 'in', 'value' => ['requested_changes'] }
      ] } })

      result = sync

      expect(result).to be_success
      expect(result.payload.summary).to include('updated' => %w[review])
      expect(review.reload.filter).to eq(requested_changes_filter)
    end

    # A work item enters the factory with the Software Factory marker, so triage and plan must not start on a
    # work item without it. A trigger of an earlier Sync gets the rule on the next Sync.
    it 'adds the Software Factory rule to the triage and plan triggers of an earlier Sync' do
      sync
      %w[triage plan].each do |key|
        trigger = managed_triggers[key]
        rules = trigger.filter.dig('work_item', 'rules').reject { |rule| rule['field'] == 'software_factory_enabled' }
        trigger.update!(filter: { 'work_item' => { 'match' => 'all', 'rules' => rules } })
      end

      result = sync

      expect(result).to be_success
      expect(result.payload.summary).to include('updated' => %w[triage plan], 'unchanged' => %w[build review])
      expect(managed_triggers['triage'].reload.filter).to eq(status_changed_filter('Start'))
      expect(managed_triggers['plan'].reload.filter).to eq(status_changed_filter('Planning breakdown'))
    end

    it 'finds a flow still stored under its old reference' do
      item = create(:ai_catalog_item, :flow, :public, organization: organization,
        foundational_flow_reference: 'resolve_dependency_bump/experimental')
      consumer = create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)
      stub_file(document.deep_merge('stages' => { 'plan' => { 'flow' => 'resolve_dependency_bump/v1' } }).to_yaml)

      sync

      expect(managed_triggers['plan'].ai_catalog_item_consumer_id).to eq(consumer.id)
    end

    it 'leaves a trigger alone when the file still matches it' do
      sync

      expect(Ai::FlowTriggers::UpdateService).not_to receive(:new)

      result = sync

      expect(result).to be_success
      expect(result.payload.summary).to include('unchanged' => %w[triage plan build review], 'updated' => [])
    end

    it 'updates the trigger of a stage that changed in the file' do
      sync
      build = managed_triggers['build']
      stub_file(document.deep_merge('stages' => { 'build' => { 'mark_merge_requests_ready' => false } }).to_yaml)

      result = sync

      expect(result.payload.summary).to include('updated' => %w[build], 'unchanged' => %w[triage plan review])
      expect(build.reload).to have_attributes(ready_merge_requests_on_finish: false, factory_stage: 'build')
      expect(project.ai_flow_triggers.count).to eq(4)
    end

    it 'deletes the trigger of a stage that left the file' do
      sync
      stub_file(document.merge('stages' => stages.except('review')).to_yaml)

      result = sync

      expect(result.payload.summary).to include('deleted' => %w[review])
      expect(managed_triggers.keys).to contain_exactly('triage', 'plan', 'build')
    end

    it 'deletes every managed trigger when the file is absent, and keeps the unmanaged ones' do
      create_trigger(description: 'Software Factory: build', stage: 'build')
      unmanaged = create_trigger(description: 'Triage on mention')
      stub_file(nil)

      result = sync

      expect(result).to be_success
      expect(result.payload.summary).to include('deleted' => %w[build], 'created' => [])
      expect(project.ai_flow_triggers).to contain_exactly(unmanaged)
    end

    it 'adopts an unmanaged trigger that carries the description of a stage, through the audited update' do
      existing = create_trigger(description: 'Software Factory: build')
      allow(Gitlab::Audit::Auditor).to receive(:audit).and_call_original
      expect(Gitlab::Audit::Auditor).to receive(:audit)
        .with(hash_including(name: 'flow_trigger_updated', target: existing)).and_call_original

      result = sync

      expect(result.payload.summary).to include('adopted' => %w[build], 'created' => %w[triage plan review])
      expect(existing.reload).to have_attributes(
        factory_stage: 'build',
        event_types: [work_item_event],
        filter: status_changed_filter('In dev')
      )
      expect(project.ai_flow_triggers.count).to eq(4)
    end

    # dev-bureau's setup-factory made triage triggers with a work item type rule and without the marker rule.
    it 'adopts a triage trigger of setup-factory and gives it the Software Factory rule' do
      existing = create(:ai_flow_trigger, :for_catalog_consumer, project: project,
        ai_catalog_item_consumer: consumers[triage_flow], description: 'Software Factory: triage',
        event_types: [work_item_event],
        filter: { 'work_item' => { 'rules' => [
          { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
          { 'field' => 'status.name', 'operator' => 'in', 'value' => ['Start'] },
          { 'field' => 'work_item_type_id', 'operator' => 'in', 'value' => [1] } # the Issue type
        ] } })

      result = sync

      expect(result.payload.summary).to include('adopted' => %w[triage])
      expect(existing.reload).to have_attributes(factory_stage: 'triage', filter: status_changed_filter('Start'))
    end

    it 'clears the goals of the trigger it adopts' do
      existing = create(:ai_flow_trigger, :for_catalog_consumer, :with_goals, project: project,
        ai_catalog_item_consumer: consumers[build_flow], description: 'Software Factory: build')

      result = sync

      expect(result.payload.summary).to include('adopted' => %w[build])
      expect(existing.reload).to have_attributes(factory_stage: 'build', goals: {})
    end

    it 'does not adopt an external agent trigger that carries the description of a stage' do
      external = create(:ai_flow_trigger, project: project, description: 'Software Factory: build')

      result = sync

      expect(result.payload.summary).to include('adopted' => [], 'created' => %w[triage plan build review])
      expect(external.reload).to have_attributes(factory_stage: nil, config_path: be_present)
      expect(project.ai_flow_triggers.count).to eq(5)
    end

    it 'does not adopt a scheduled trigger that carries the description of a stage' do
      scheduled = create(:ai_flow_trigger, :autonomous, project: project,
        ai_catalog_item_consumer: consumers[build_flow], description: 'Software Factory: build',
        filter: { 'scheduled' => { 'frequency' => 'DAILY', 'minute' => 30, 'hour' => 14 } })

      result = sync

      expect(result.payload.summary).to include('adopted' => [], 'created' => %w[triage plan build review])
      expect(scheduled.reload).to have_attributes(
        factory_stage: nil, event_types: [Ai::FlowTrigger::EVENT_TYPES[:scheduled]]
      )
      expect(project.ai_flow_triggers.count).to eq(5)
    end

    it 'records the stage when the trigger to adopt cannot be updated' do
      create_trigger(description: 'Software Factory: build')
      allow_next_instance_of(Ai::FlowTriggers::UpdateService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'nope'))
      end

      result = sync

      expect(result).to be_error
      expect(result.reason).to eq(:partial)
      expect(result.payload.summary).to include(
        'adopted' => [], 'created' => %w[triage plan review], 'failed' => [{ 'stage' => 'build', 'message' => 'nope' }]
      )
      expect(managed_triggers.keys).to contain_exactly('triage', 'plan', 'review')
    end

    it 'fails the stage whose flow was disabled after the file was validated' do
      other_flow = create(:ai_catalog_item, :flow, :public, organization: organization)
      stages['build']['flow'] = other_flow.id
      stub_file(document.to_yaml)
      shape_only = Gitlab::Ai::DapFactory::Validator.new(content: document.to_yaml, project: nil)
      allow(Gitlab::Ai::DapFactory::Validator).to receive(:new).and_return(shape_only)

      expect(Gitlab::AppJsonLogger).to receive(:warn).with(
        hash_including('message' => 'DAP Factory Sync could not apply a stage', 'factory_stage' => 'build')
      )

      result = sync

      expect(result).to be_error
      expect(result.reason).to eq(:partial)
      expect(result.payload).to have_attributes(status: 'partial', commit_sha: head_sha)
      expect(result.payload.summary).to include(
        'created' => %w[triage plan review],
        'failed' => [{ 'stage' => 'build', 'message' => "#{other_flow.id} is not a flow enabled in this project." }]
      )
      expect(managed_triggers.keys).to contain_exactly('triage', 'plan', 'review')
    end

    context 'when the user cannot manage flow triggers' do
      let(:current_user) { developer }

      it 'changes nothing and records the failure' do
        result = sync

        expect(result).to be_error
        expect(result.reason).to eq(:failed)
        expect(result.payload).to have_attributes(status: 'failed', commit_sha: head_sha)
        expect(result.payload.errors).to contain_exactly(
          'path' => nil, 'code' => 'failed',
          'message' => 'The user who pushed cannot manage flow triggers. No triggers were changed.'
        )
        expect(project.ai_flow_triggers).to be_empty
      end
    end

    it 'keeps the triggers when the file is invalid' do
      managed = create_trigger(description: 'Software Factory: build', stage: 'build')
      stub_file(document.merge('factory' => ['x']).to_yaml)

      result = sync

      expect(result).to be_error
      expect(result.reason).to eq(:invalid)
      expect(result.payload).to have_attributes(status: 'invalid', commit_sha: head_sha)
      expect(result.payload.errors).to contain_exactly(
        hash_including('path' => 'factory', 'code' => 'invalid_factory')
      )
      expect(project.ai_flow_triggers).to contain_exactly(managed)
    end

    it 'keeps every managed trigger when the file uses a newer schema' do
      sync
      before_attributes = project.ai_flow_triggers.map(&:attributes)
      expect(managed_triggers.keys).to contain_exactly('triage', 'plan', 'build', 'review')

      stub_file(document.merge(
        'schema' => 2,
        'stages' => { 'triage' => { 'enabled' => true, 'manual' => true, 'checkpoint' => true } }
      ).to_yaml)

      result = sync

      expect(result.reason).to eq(:invalid)
      expect(result.payload).to have_attributes(status: 'invalid', commit_sha: head_sha)
      expect(result.payload.errors).to contain_exactly(
        hash_including('path' => 'schema', 'code' => 'unsupported_schema')
      )
      expect(project.ai_flow_triggers.reload.map(&:attributes)).to match_array(before_attributes)
    end

    it 'treats a file over the size limit as invalid without reading all of it' do
      stub_file('#' * described_class::READ_LIMIT)

      result = sync

      expect(result.reason).to eq(:invalid)
      expect(result.payload.errors).to contain_exactly(hash_including('code' => 'too_large'))
    end

    it 'keeps the triggers when the file cannot be read' do
      managed = create_trigger(description: 'Software Factory: build', stage: 'build')
      allow(project.repository).to receive(:blob_at).with(head_sha, path, limit: described_class::READ_LIMIT)
        .and_raise(GRPC::Unavailable)

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(instance_of(GRPC::Unavailable), project_id: project.id)

      result = sync

      expect(result).to be_error
      expect(result.reason).to eq(:failed)
      expect(result.payload.errors).to contain_exactly(
        hash_including('message' => 'Could not read the file from the repository. No triggers were changed.')
      )
      expect(project.ai_flow_triggers).to contain_exactly(managed)
    end

    it 'fails when the default branch has no commits' do
      empty_project = create(:project, group: group)

      result = described_class.new(project: empty_project, current_user: current_user).execute

      expect(result).to be_error
      expect(result.reason).to eq(:failed)
      expect(result.payload).to have_attributes(status: 'failed', commit_sha: nil)
      expect(result.payload.errors).to contain_exactly(
        hash_including('message' => 'The default branch has no commits.')
      )
    end

    it 'does not run while another Sync holds the lease for the project' do
      stub_exclusive_lease_taken(Ai::DapFactory::WriterLease.key(project), timeout: Ai::DapFactory::WriterLease::LEASE_TTL)

      result = sync

      expect(result).to be_error
      expect(result.reason).to eq(:lease_taken)
      expect(project.ai_flow_triggers).to be_empty
      expect(Ai::DapFactory::SyncResult.for(project)).to be_nil
    end
  end
end
