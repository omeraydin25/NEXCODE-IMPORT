# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::AddApproversToRulesWorker, feature_category: :security_policy_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }

  let(:project_id) { project.id }
  let(:project_ids) { [project_id] }
  let(:user_ids) { [user.id] }
  let(:data) { { project_ids: project_ids, user_ids: user_ids } }
  let(:authorizations_event) { ProjectAuthorizations::AuthorizationsAddedEvent.new(data: data) }
  let(:licensed_feature) { true }

  before do
    stub_licensed_features(security_orchestration_policies: licensed_feature)
  end

  it_behaves_like 'subscribes to event' do
    let(:event) { authorizations_event }

    before do
      create(:scan_result_policy_read, project: project)
    end

    it 'calls Security::ScanResultPolicies::AddApproversToRulesService' do
      expect_next_instance_of(
        Security::ScanResultPolicies::AddApproversToRulesService,
        project: project, configurations_by_id: an_instance_of(Hash)
      ) do |service|
        expect(service).to receive(:execute).with([user.id])
      end

      consume_event(subscriber: described_class, event: authorizations_event)
    end

    context 'with multiple projects' do
      let_it_be(:another_project) { create(:project) }
      let(:project_ids) { [project.id, another_project.id] }

      context 'when all projects has scan_result_policy_reads' do
        before do
          create(:scan_result_policy_read, project: another_project)
        end

        it 'calls Security::ScanResultPolicies::AddApproversToRulesService for all projects' do
          expect_next_instance_of(
            Security::ScanResultPolicies::AddApproversToRulesService,
            project: project, configurations_by_id: an_instance_of(Hash)
          ) do |service|
            expect(service).to receive(:execute).with([user.id])
          end

          expect_next_instance_of(
            Security::ScanResultPolicies::AddApproversToRulesService,
            project: another_project, configurations_by_id: an_instance_of(Hash)
          ) do |service|
            expect(service).to receive(:execute).with([user.id])
          end

          consume_event(subscriber: described_class, event: authorizations_event)
        end
      end

      context 'when only one project has scan_result_policy_reads' do
        it 'calls Security::ScanResultPolicies::AddApproversToRulesService for project with scan_result_policy_reads' do
          expect_next_instance_of(
            Security::ScanResultPolicies::AddApproversToRulesService,
            project: project, configurations_by_id: an_instance_of(Hash)
          ) do |service|
            expect(service).to receive(:execute).with([user.id])
          end

          consume_event(subscriber: described_class, event: authorizations_event)
        end
      end
    end
  end

  context 'when the project does not exist' do
    let(:project_id) { non_existing_record_id }

    it 'does not call Security::ScanResultPolicies::AddApproversToRulesService' do
      expect(Security::ScanResultPolicies::AddApproversToRulesService).not_to receive(:new)

      expect { consume_event(subscriber: described_class, event: authorizations_event) }.not_to raise_exception
    end
  end

  context 'when the user_ids are empty' do
    let(:user_ids) { [] }

    it 'does not call Security::ScanResultPolicies::AddApproversToRulesService' do
      expect(Security::ScanResultPolicies::AddApproversToRulesService).not_to receive(:new)

      expect { consume_event(subscriber: described_class, event: authorizations_event) }.not_to raise_exception
    end
  end

  context 'when the feature is not licensed' do
    let(:licensed_feature) { false }

    it 'does not call Security::ScanResultPolicies::AddApproversToRulesService' do
      expect(Security::ScanResultPolicies::AddApproversToRulesService).not_to receive(:new)

      expect { consume_event(subscriber: described_class, event: authorizations_event) }.not_to raise_exception
    end
  end

  context 'with multiple projects sharing a policy configuration' do
    let_it_be(:group) { create(:group, :with_security_orchestration_policy_configuration) }
    let_it_be(:configuration) { group.security_orchestration_policy_configuration }
    let_it_be(:projects) { create_list(:project, 4, group: group) }
    let_it_be(:framework) { create(:compliance_framework, namespace: group) }
    let_it_be(:project_rules) do
      projects.map do |project|
        project.add_developer(user)
        create(:compliance_framework_project_setting, project: project, compliance_management_framework: framework)
        create(:scan_result_policy_read, project: project, security_orchestration_policy_configuration: configuration)
        create(:approval_project_rule, project: project, security_orchestration_policy_configuration: configuration,
          orchestration_policy_idx: 0)
      end
    end

    let(:project_ids) { projects.map(&:id) }
    let(:policies_yaml) do
      build(:orchestration_policy_yaml, approval_policy: [
        build(:approval_policy, policy_scope: { compliance_frameworks: [{ id: framework.id }] }, actions: [
          { type: 'require_approval', approvals_required: 1, user_approvers_ids: [user.id] }
        ])
      ])
    end

    before do
      allow_next_instance_of(Repository) do |repository|
        allow(repository).to receive(:blob_data_at).and_return(policies_yaml)
      end
    end

    it 'adds the user to the rules of every project' do
      described_class.new.handle_event(authorizations_event)

      expect(project_rules.map { |rule| rule.reload.users }).to all(contain_exactly(user))
    end

    it 'loads group and configuration state once for the batch', :aggregate_failures do
      recorder = ActiveRecord::QueryRecorder.new { described_class.new.handle_event(authorizations_event) }

      tables = %w[organizations security_policy_settings namespace_settings project_compliance_framework_settings]

      tables.each do |table|
        # Rails 8.2 uniqueness validations select the id of a conflicting record, which is not a load
        loads = recorder.log.count do |sql|
          sql.start_with?(%(SELECT "#{table}".)) && !sql.start_with?(%(SELECT "#{table}"."id" FROM))
        end

        expect(loads).to eq(1), table
      end
    end

    it 'validates the shared configuration once per batch' do
      expect(Security::OrchestrationPolicyConfiguration::POLICY_SCHEMA).to receive(:valid?).once.and_call_original

      described_class.new.handle_event(authorizations_event)
    end

    context 'when the shared configuration is invalid' do
      let(:policies_yaml) { 'approval_policy: invalid' }

      it 'validates it once per batch and adds no approvers' do
        expect(Security::OrchestrationPolicyConfiguration::POLICY_SCHEMA).to receive(:valid?).once.and_call_original

        described_class.new.handle_event(authorizations_event)

        expect(project_rules.map { |rule| rule.reload.users }).to all(be_empty)
      end
    end

    it 'runs a constant number of queries per additional project' do
      handle = ->(ids) do
        data = { project_ids: ids, user_ids: user_ids }
        event = ProjectAuthorizations::AuthorizationsAddedEvent.new(data: data)
        ActiveRecord::QueryRecorder.new { described_class.new.handle_event(event) }
      end

      two_projects = handle.call(project_ids.first(2))
      four_projects = handle.call(project_ids)

      # What remains per project is the members, configuration and approval rule lookups plus the insert.
      # Validating the shared configuration per project used to reload its policy repository (3 more).
      expect((four_projects.count - two_projects.count) / 2).to be <= 6
    end
  end

  describe '.projects' do
    context 'when event data contains project_id' do
      let(:data) { { project_id: project.id, user_ids: user_ids } }

      it 'returns projects with the given project_id' do
        expect(described_class.projects(authorizations_event)).to contain_exactly(project)
      end
    end

    context 'when event data contains project_ids' do
      let_it_be(:another_project) { create(:project) }
      let(:project_ids) { [project.id, another_project.id] }

      it 'returns projects with the given project_ids' do
        expect(described_class.projects(authorizations_event)).to contain_exactly(project, another_project)
      end
    end
  end

  describe '.dispatch?' do
    subject { described_class.dispatch?(authorizations_event) }

    context 'when project does not exist' do
      let(:project_id) { non_existing_record_id }

      it { is_expected.to be_falsey }
    end

    context 'when project exists' do
      context 'when feature is not licensed' do
        let(:licensed_feature) { false }

        it { is_expected.to be_falsey }
      end

      context 'when feature is licensed' do
        let(:licensed_feature) { true }

        context 'when project does not have scan_result_policy_reads' do
          it { is_expected.to be_falsey }
        end

        context 'when project has scan_result_policy_reads' do
          before do
            create(:scan_result_policy_read, project: project)
          end

          it { is_expected.to be true }
        end

        context 'with multiple projects' do
          it 'executes 2 queries' do
            project1 = create(:project)
            create(:scan_result_policy_read, project: project1)

            data = { project_ids: [project1.id], user_ids: user_ids }
            event = ProjectAuthorizations::AuthorizationsAddedEvent.new(data: data)
            control = ActiveRecord::QueryRecorder.new { described_class.dispatch?(event) }
            # There are 4 queries but since we stub licensed_features, we assert 3 queries
            expect(control.count).to eq(3)

            projects = create_list(:project, 5)
            data = { project_ids: projects.map(&:id), user_ids: user_ids }
            event = ProjectAuthorizations::AuthorizationsAddedEvent.new(data: data)
            expect do
              described_class.dispatch?(event)
            end.to issue_same_number_of_queries_as(control).allow_skip_cache_inconsistency
          end
        end
      end
    end

    context 'with project_id' do
      let(:data) { { project_id: project.id, user_ids: user_ids } }

      context 'when project has scan_result_policy_reads' do
        before do
          create(:scan_result_policy_read, project: project)
        end

        it { is_expected.to be true }
      end

      context 'when project does not have scan_result_policy_reads' do
        it { is_expected.to be_falsey }
      end
    end

    context 'with multiple projects' do
      let_it_be(:another_project) { create(:project) }
      let(:project_ids) { [project.id, another_project.id] }

      context 'when another_project does not have scan_result_policy_reads' do
        before do
          create(:scan_result_policy_read, project: project)
        end

        it { is_expected.to be true }
      end

      context 'when no project has scan_result_policy_reads' do
        it { is_expected.to be_falsey }
      end
    end

    context 'without project_id and project_ids in event data' do
      let(:data) { { user_ids: user_ids } }

      it { is_expected.to be_falsey }
    end
  end
end
