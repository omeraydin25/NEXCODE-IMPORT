# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItemPolicy, feature_category: :team_planning do
  include ExternalAuthorizationServiceHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:admin, freeze: false) { create(:user, :admin) }
  let_it_be(:guest, freeze: false) { create(:user) }
  let_it_be(:planner, freeze: false) { create(:user) }
  let_it_be(:reporter, freeze: false) { create(:user) }
  let_it_be(:owner, freeze: false) { create(:user) }
  let_it_be(:group, freeze: false) do
    create(:group, :public).tap do |g|
      g.add_guest(guest)
      g.add_planner(planner)
      g.add_reporter(reporter)
      g.add_owner(owner)
    end
  end

  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:support_bot, freeze: false) { create(:support_bot) }

  subject(:policy) { described_class.new(user, work_item) }

  context 'when continuous GitHub sync is on' do
    let_it_be_with_reload(:connected_project) { create(:project, :private) }
    let_it_be(:connected_user) { create(:user, guest_of: connected_project) }
    let_it_be(:connected_work_item) { create(:work_item, project: connected_project) }
    let_it_be(:import_sync_repository) do
      connected_project.update!(import_type: 'github')

      create(:import_sync_repository, project: connected_project,
        authority_state: :provider_canonical)
    end

    before do
      connected_project.association(:import_sync_repository).reset
    end

    context 'for a guest on a connected work item' do
      let(:user) { connected_user }
      let(:work_item) { connected_work_item }

      it 'keeps the work item readable but blocks link and parent mutations' do
        expect_allowed(:read_work_item)
        expect_disallowed(:admin_work_item_link, :admin_parent_link, :admin_issue_relation)
      end
    end

    context 'for a guest on a work item in a project with continuous GitHub sync off' do
      let_it_be_with_reload(:disconnected_project) { create(:project, :private) }
      let_it_be(:disconnected_user) { create(:user, guest_of: disconnected_project) }
      let_it_be(:disconnected_work_item) { create(:work_item, project: disconnected_project) }
      let_it_be(:disconnected_import_sync_repository) do
        disconnected_project.update!(import_type: 'github')

        create(:import_sync_repository, project: disconnected_project,
          authority_state: :gitlab_canonical)
      end

      let(:user) { disconnected_user }
      let(:work_item) { disconnected_work_item }

      before do
        disconnected_project.association(:import_sync_repository).reset
      end

      it 'restores link and parent mutations' do
        expect_allowed(:admin_work_item_link, :admin_parent_link, :admin_issue_relation)
      end
    end

    context 'for an owner on a group level work item with no project' do
      let(:user) { owner }
      let(:work_item) { create(:work_item, :group_level, namespace: group) }

      before do
        stub_licensed_features(epics: true)
      end

      it 'allows link and parent mutations' do
        expect_allowed(:admin_work_item_link, :admin_parent_link)
      end
    end
  end

  context 'when work item has a synced epic' do
    let_it_be_with_reload(:work_item) { create(:epic, :with_synced_work_item, group: group).work_item }
    let_it_be_with_reload(:confidential_work_item) do
      create(:epic, :with_synced_work_item, confidential: true, group: group).work_item
    end

    before do
      stub_licensed_features(issuable_resource_links: true, epics: true)
      allow_next_instance_of(::Gitlab::Llm::FeatureAuthorizer) do |instance|
        allow(instance).to receive(:allowed?).and_return(false)
      end
    end

    context 'when summarize_comments is authorized' do
      before do
        allow_next_instance_of(::Gitlab::Llm::FeatureAuthorizer) do |instance|
          allow(instance).to receive(:allowed?).and_return(true)
        end

        allow(group).to receive(:duo_features_enabled).and_return(true)
      end

      context 'with a guest' do
        let(:user) { guest }

        it { expect_allowed(:read_issue, :read_work_item, :summarize_comments) }

        context 'with a confidential work item' do
          let(:work_item) { confidential_work_item }

          it { expect_disallowed(:read_issue, :read_work_item, :summarize_comments) }
        end
      end

      context 'with an owner on a confidential work item' do
        let(:user) { owner }
        let(:work_item) { confidential_work_item }

        it { expect_allowed(:summarize_comments) }
      end
    end

    context 'with the support bot' do
      let(:user) { support_bot }

      context 'when service desk is enabled' do
        before do
          allow(::Gitlab::Email::IncomingEmail).to receive_messages(enabled?: true, supports_wildcard?: true)
          allow_next_found_instance_of(Project) do |instance|
            allow(instance).to receive(:service_desk_enabled?).and_return(true)
          end
        end

        it { expect_allowed(:admin_parent_link, :read_work_item) }
      end

      context 'when service desk is disabled' do
        it { expect_disallowed(:admin_parent_link) }
      end
    end

    context 'with a guest linking epic work items' do
      let(:user) { guest }

      context 'when related_epics feature is available' do
        before do
          stub_licensed_features(related_epics: true, epics: true)
        end

        it { expect_allowed(:admin_work_item_link) }
      end

      context 'when related_epics feature is not available' do
        before do
          stub_licensed_features(related_epics: false, epics: true)
        end

        it { expect_disallowed(:admin_work_item_link) }
      end
    end

    context 'when external authorization is enabled' do
      before do
        enable_external_authorization_service_check
      end

      where(role: %i[guest reporter owner])

      with_them do
        let(:user) { public_send(role) }

        it { expect_disallowed(:read_work_item) }
      end

      context 'with an anonymous user' do
        let(:user) { nil }

        it { expect_disallowed(:read_work_item) }
      end

      context 'with an admin' do
        let(:user) { admin }

        context 'when admin mode is enabled', :enable_admin_mode do
          it { expect_allowed(:read_work_item) }
        end

        context 'when admin mode is disabled' do
          it { expect_disallowed(:read_work_item) }
        end
      end

      context 'with a reporter' do
        let(:user) { reporter }

        context 'with a work item with no synced epic' do
          let(:work_item) { create(:work_item, project: project) }

          it { expect_allowed(:read_work_item) }
        end

        context 'with an epic-type work item with no synced epic' do
          let(:work_item) { create(:work_item, :epic, project: project) }

          it { expect_allowed(:read_work_item) }
        end
      end
    end

    context 'when epics feature is not licensed' do
      let(:user) { reporter }

      before do
        stub_licensed_features(issuable_resource_links: true, epics: false)
      end

      it { expect_disallowed(:read_work_item) }
    end
  end

  context 'with move and clone permission on various work item types' do
    let_it_be(:issue, freeze: false) { create(:work_item, :issue, project: project) }
    let_it_be(:incident, freeze: false) { create(:work_item, :incident, project: project) }
    let_it_be(:test_case, freeze: false) { create(:work_item, :test_case, project: project) }
    let_it_be(:task, freeze: false) { create(:work_item, :task, project: project) }
    let_it_be(:objective, freeze: false) { create(:work_item, :objective, project: project) }
    let_it_be(:key_result, freeze: false) { create(:work_item, :key_result, project: project) }
    let_it_be(:epic, freeze: false) { create(:work_item, :epic, namespace: group) }

    let(:user) { owner }
    let(:move_and_clone_permissions) { [:move_work_item, :move_issue, :clone_work_item, :clone_issue] }

    where(:work_item, :allowed) do
      ref(:issue)      | true
      ref(:incident)   | true
      ref(:test_case)  | true
      ref(:task)       | false
      ref(:objective)  | false
      ref(:key_result) | false
      ref(:epic)       | false
    end

    with_them do
      it 'checks move and clone permissions' do
        allowed ? expect_allowed(*move_and_clone_permissions) : expect_disallowed(*move_and_clone_permissions)
      end
    end
  end

  context 'when work item type is epic' do
    let_it_be(:author, freeze: false) { create(:user) }
    let_it_be(:assignee, freeze: false) { create(:user) }
    let_it_be(:project_epic, freeze: false) { create(:work_item, :epic, project: project) }

    context 'when epics feature is available' do
      before do
        stub_licensed_features(epics: true)
      end

      context 'with a guest' do
        let(:user) { guest }
        let(:work_item) { project_epic }

        it { expect_allowed(:read_work_item) }
      end

      context 'when project_work_item_epics feature flag is disabled' do
        before do
          stub_feature_flags(project_work_item_epics: false)
        end

        it_behaves_like 'prevents access to project-level {issues|work_items} with type Epic', :work_item
      end
    end

    context 'when epics feature is not available' do
      before do
        stub_licensed_features(epics: false)
      end

      it_behaves_like 'prevents access to project-level {issues|work_items} with type Epic', :work_item
    end

    context 'with a hidden work item' do
      let(:banned_user) { create(:user, :banned) }
      let(:work_item) { create(:work_item, :task, project: project, author: banned_user) }

      context 'with a non-admin user' do
        let(:user) { create(:user) }

        it { expect_disallowed(:read_work_item, :update_work_item, :admin_work_item) }
      end

      context 'with an admin', :enable_admin_mode do
        let(:user) { admin }

        it { expect_allowed(:read_work_item, :update_work_item, :admin_work_item) }
      end
    end
  end

  describe 'create_work_item_decision' do
    let_it_be(:work_item, freeze: false) { create(:work_item, project: project) }
    let(:user) { reporter }

    it { expect_allowed(:create_work_item_decision) }

    context 'when the user cannot update the work item' do
      before do
        stub_permissions(update_work_item: false)
      end

      it { expect_disallowed(:create_work_item_decision) }
    end

    context 'when the user cannot read internal notes' do
      before do
        stub_permissions(read_internal_note: false)
      end

      it { expect_disallowed(:create_work_item_decision) }
    end
  end

  describe 'read_work_item_decision' do
    let_it_be(:work_item, freeze: false) { create(:work_item, project: project) }
    let(:user) { reporter }

    it { expect_allowed(:read_work_item_decision) }

    context 'when the user cannot read the work item' do
      before do
        stub_permissions(read_work_item: false)
      end

      it { expect_disallowed(:read_work_item_decision) }
    end

    context 'when the user cannot read internal notes' do
      before do
        stub_permissions(read_internal_note: false)
      end

      it { expect_disallowed(:read_work_item_decision) }
    end

    # Read must not depend on edit access, so archived projects keep the decision log readable
    context 'when the user cannot update the work item' do
      before do
        stub_permissions(update_work_item: false)
      end

      it { expect_allowed(:read_work_item_decision) }
    end
  end

  describe 'update_work_item_decision' do
    let_it_be(:work_item, freeze: false) { create(:work_item, project: project) }
    let(:user) { reporter }

    it { expect_allowed(:update_work_item_decision) }

    context 'when the user cannot update the work item' do
      before do
        stub_permissions(update_work_item: false)
      end

      it { expect_disallowed(:update_work_item_decision) }
    end

    context 'when the user cannot read internal notes' do
      before do
        stub_permissions(read_internal_note: false)
      end

      it { expect_disallowed(:update_work_item_decision) }
    end
  end

  describe 'delete_work_item_decision' do
    let_it_be(:work_item, freeze: false) { create(:work_item, project: project) }
    let(:user) { reporter }

    it { expect_allowed(:delete_work_item_decision) }

    context 'when the user cannot update the work item' do
      before do
        stub_permissions(update_work_item: false)
      end

      it { expect_disallowed(:delete_work_item_decision) }
    end

    context 'when the user cannot read internal notes' do
      before do
        stub_permissions(read_internal_note: false)
      end

      it { expect_disallowed(:delete_work_item_decision) }
    end
  end

  describe 'read_work_item_agent_plan' do
    let_it_be(:private_project, freeze: false) { create(:project, :private) }
    let_it_be(:planner_user, freeze: false) { create(:user, planner_of: private_project) }
    let_it_be(:work_item) { create(:work_item, project: private_project) }

    let(:current_user) { planner_user }

    subject { described_class.new(current_user, work_item) }

    it { expect_allowed(:read_work_item_agent_plan) }

    context 'when the user cannot read the work item' do
      before do
        stub_permissions(read_work_item: false)
      end

      it { expect_disallowed(:read_work_item_agent_plan) }
    end

    context 'when the user cannot read internal notes' do
      before do
        stub_permissions(read_internal_note: false)
      end

      it { expect_disallowed(:read_work_item_agent_plan) }
    end

    context 'when the user is an auditor' do
      let(:current_user) { create(:user, :auditor) }

      before do
        stub_licensed_features(auditor_user: true)
      end

      it 'can read the work item but not the agent plan', :aggregate_failures do
        expect_allowed(:read_work_item)
        expect_disallowed(:read_work_item_agent_plan)
      end
    end

    context 'when the work item is confidential' do
      let_it_be(:work_item) { create(:work_item, :confidential, project: private_project) }

      it { expect_allowed(:read_work_item_agent_plan) }
    end

    context 'when the work item is hidden' do
      let_it_be(:work_item) { create(:work_item, project: private_project, author: create(:user, :banned)) }

      it { expect_disallowed(:read_work_item_agent_plan) }

      context 'when the user is an admin in admin mode', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:read_work_item_agent_plan) }
      end
    end

    context 'when work items are disabled for the project' do
      let_it_be(:issues_disabled_project) { create(:project, :private, :issues_disabled) }
      let_it_be(:work_item) { create(:work_item, project: issues_disabled_project) }

      let(:current_user) { create(:user, planner_of: issues_disabled_project) }

      it { expect_disallowed(:read_work_item_agent_plan) }
    end
  end

  describe 'generate_work_item_agent_plan' do
    let_it_be(:private_project, freeze: false) { create(:project, :private) }
    let_it_be(:developer_user, freeze: false) { create(:user, developer_of: private_project) }
    let_it_be(:work_item) { create(:work_item, project: private_project) }

    let(:current_user) { developer_user }
    let(:duo_access) { true }

    subject { described_class.new(current_user, work_item) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(anything, :duo_workflow).and_return(true)
      stub_ee_application_setting(duo_features_enabled: true)
      allow(current_user).to receive(:allowed_to_use?).and_return(duo_access)
    end

    it { expect_allowed(:generate_work_item_agent_plan) }

    context 'when the user has no GitLab Duo access' do
      let(:duo_access) { false }

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end

    context 'when the user is a planner' do
      let(:current_user) { create(:user, planner_of: private_project) }

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end

    context 'when the user is a guest who authored the work item' do
      let_it_be(:guest_user) { create(:user, guest_of: private_project) }
      let_it_be(:work_item) { create(:work_item, project: private_project, author: guest_user) }

      let(:current_user) { guest_user }

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end

    context 'when the project is archived' do
      let_it_be(:archived_project) { create(:project, :private, :archived) }
      let_it_be(:work_item) { create(:work_item, project: archived_project) }

      let(:current_user) { create(:user, developer_of: archived_project) }

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end

    context 'when work items are disabled for the project' do
      let_it_be(:issues_disabled_project) { create(:project, :private, :issues_disabled) }
      let_it_be(:work_item) { create(:work_item, project: issues_disabled_project) }

      let(:current_user) { create(:user, developer_of: issues_disabled_project) }

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end

    context 'when the work item belongs to a group' do
      let_it_be(:private_group) { create(:group, :private) }
      let_it_be(:work_item) { create(:work_item, :group_level, namespace: private_group) }

      let(:current_user) { create(:user, developer_of: private_group) }

      before do
        stub_licensed_features(epics: true, ai_workflows: true)
      end

      it { expect_disallowed(:generate_work_item_agent_plan) }
    end
  end
end
