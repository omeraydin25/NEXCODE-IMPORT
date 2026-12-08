# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::CascadeDuoSettingsService, feature_category: :ai_abstraction_layer do
  let(:setting_attributes) { { 'duo_features_enabled' => true } }
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:subgroup) { create(:group, parent: group) }
  let_it_be_with_reload(:project) { create(:project, :repository, group: group) }
  let_it_be_with_reload(:group2) { create(:group) }
  let_it_be_with_reload(:subgroup2) { create(:group, parent: group2) }
  let_it_be_with_reload(:project2) { create(:project, :repository, group: group2) }

  subject(:service) { described_class.new(setting_attributes, current_user: user) }

  describe '#cascade_for_group' do
    context 'when updating invalid setting value' do
      let(:setting_attributes) do
        { 'invalid_setting_key' => 'invalid_setting_value', 'duo_remote_flows_enabled' => true }
      end

      it 'raises ArgumentError' do
        expect { service }.to raise_error(ArgumentError)
      end
    end

    context 'when duo_features_enabled is true' do
      it 'updates subgroups and projects for given group to true' do
        # Initialize with duo_features_enabled: false
        [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(duo_features_enabled: false) }
        [project2, project].each { |p| p.project_setting.update!(duo_features_enabled: false) }

        service.cascade_for_group(group2)
        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_features_enabled).to be(true)
        expect(group.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(true)
        expect(project2.project_setting.duo_features_enabled).to be(true)
        expect(project.project_setting.duo_features_enabled).to be(true)
      end
    end

    describe 'scheduling the foundational flows sync' do
      using RSpec::Parameterized::TableSyntax

      where(:setting_attributes, :schedules_sync) do
        { 'duo_features_enabled' => false }          | true
        { 'lock_duo_features_enabled' => true }      | true
        { 'duo_remote_flows_enabled' => false }      | true
        { 'auto_duo_code_review_enabled' => false }  | false
      end

      with_them do
        it 'schedules the sync only for settings that decide which projects may have foundational flows' do
          if schedules_sync
            expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
              .to receive(:perform_async).with(group.id, user.id, nil)
          else
            expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).not_to receive(:perform_async)
          end

          service.cascade_for_group(group)
        end
      end
    end

    context 'when duo_code_suggestions_enabled is false' do
      let(:setting_attributes) { { 'duo_code_suggestions_enabled' => false } }

      it 'updates subgroups and projects for the given group to false' do
        project.project_setting.update!(duo_code_suggestions_enabled: true)

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.duo_code_suggestions_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_code_suggestions_enabled).to be(false)
        expect(project.project_setting.duo_code_suggestions_enabled).to be(false)
      end
    end

    context 'when ai_audit_events_storage_enabled is true' do
      let(:setting_attributes) { { 'ai_audit_events_storage_enabled' => true } }

      it 'updates subgroups and projects for the given group to true' do
        [group, subgroup].each { |g| g.namespace_settings.update!(ai_audit_events_storage_enabled: false) }
        project.project_setting.update!(ai_audit_events_storage_enabled: false)

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.ai_audit_events_storage_enabled).to be(true)
        expect(subgroup.namespace_settings.ai_audit_events_storage_enabled).to be(true)
        expect(project.project_setting.ai_audit_events_storage_enabled).to be(true)
      end
    end

    context 'when ai_governance_enabled is true' do
      let(:setting_attributes) { { 'ai_governance_enabled' => true } }

      it 'updates subgroups and projects for the given group to true' do
        [group, subgroup].each { |g| g.namespace_settings.update!(ai_governance_enabled: false) }
        project.project_setting.update!(ai_governance_enabled: false)

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.ai_governance_enabled).to be(true)
        expect(subgroup.namespace_settings.ai_governance_enabled).to be(true)
        expect(project.project_setting.ai_governance_enabled).to be(true)
      end
    end

    %w[
      ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled
    ].each do |setting_name|
      context "when #{setting_name} is true" do
        let(:setting_attributes) { { setting_name => true } }

        it 'updates subgroups and projects for the given group to true' do
          [group, subgroup].each { |g| g.namespace_settings.update!(setting_name => false) }
          project.project_setting.update!(setting_name => false)

          service.cascade_for_group(group)

          [group, subgroup].each(&:reload)
          project.reload

          expect(group.namespace_settings.public_send(setting_name)).to be(true)
          expect(subgroup.namespace_settings.public_send(setting_name)).to be(true)
          expect(project.project_setting.public_send(setting_name)).to be(true)
        end
      end
    end

    context 'when ai_agent_governance_enforcement is set' do
      let(:setting_attributes) { { 'ai_agent_governance_enforcement' => 2 } }

      it 'writes the value to subgroups and projects of the given group only' do
        [group, subgroup, group2].each { |g| g.namespace_settings.update_column(:ai_agent_governance_enforcement, 1) }
        [project, project2].each { |p| p.project_setting.update!(ai_agent_governance_enforcement: 1) }

        service.cascade_for_group(group)

        expect(subgroup.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        expect(project.project_setting.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        expect(group2.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(1)
        expect(project2.project_setting.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(1)
      end
    end

    context 'when the Duo Code Review level settings change' do
      let(:setting_attributes) do
        { 'duo_code_review_depth_allowed' => true, 'duo_code_review_default_depth' => 'standard' }
      end

      it 'writes the values to subgroups and projects of the given group only' do
        [subgroup, group2].each do |g|
          g.namespace_settings.update!(duo_code_review_depth_allowed: false, duo_code_review_default_depth: 'lite')
        end
        [project, project2].each { |p| p.project_setting.update!(duo_code_review_default_depth: 'lite') }

        service.cascade_for_group(group)

        expect(subgroup.namespace_settings.reload.read_attribute(:duo_code_review_default_depth)).to eq('standard')
        expect(subgroup.namespace_settings.read_attribute(:duo_code_review_depth_allowed)).to be(true)
        expect(project.project_setting.reload.read_attribute(:duo_code_review_default_depth)).to eq('standard')
        expect(group2.namespace_settings.reload.read_attribute(:duo_code_review_default_depth)).to eq('lite')
        expect(project2.project_setting.reload.read_attribute(:duo_code_review_default_depth)).to eq('lite')
      end
    end

    context 'when standard reviews are turned off' do
      let(:setting_attributes) { { 'duo_code_review_depth_allowed' => false } }

      it 'also resets a Standard default to Lite in subgroups and projects' do
        subgroup.namespace_settings.update!(
          duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'standard'
        )
        project.project_setting.update!(duo_code_review_default_depth: 'standard')

        service.cascade_for_group(group)

        expect(NamespaceSetting.where(namespace_id: subgroup.id)
          .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([false, 'lite'])
        expect(ProjectSetting.where(project_id: project.id)
          .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([false, 'lite'])
      end
    end

    context 'when duo_auto_mode_enabled is true' do
      let(:setting_attributes) { { 'duo_auto_mode_enabled' => true } }

      it 'updates subgroups and projects for the given group to true' do
        [group, subgroup].each { |g| g.namespace_settings.update!(duo_auto_mode_enabled: false) }
        project.project_setting.update!(duo_auto_mode_enabled: false)

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.duo_auto_mode_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_auto_mode_enabled).to be(true)
        expect(project.project_setting.duo_auto_mode_enabled).to be(true)
      end
    end

    context 'when a subgroup has the setting locked' do
      using RSpec::Parameterized::TableSyntax

      let_it_be_with_reload(:locked_subgroup) { create(:group, parent: group) }
      let_it_be_with_reload(:below_locked) { create(:group, parent: locked_subgroup) }
      let_it_be_with_reload(:locked_project) { create(:project, group: locked_subgroup) }

      where(:setting) do
        %w[
          duo_remote_flows_enabled duo_foundational_flows_enabled duo_scheduled_triggers_enabled
          duo_code_suggestions_enabled duo_custom_agents_enabled duo_custom_flows_enabled
          duo_external_agents_enabled duo_auto_mode_enabled
          ai_governance_dap_dashboard_enabled ai_governance_external_agents_dashboard_enabled
          ai_governance_mcp_auditing_enabled
        ]
      end

      with_them do
        let(:setting_attributes) { { setting => true } }
        let(:on_projects) { described_class::GROUP_ONLY_SETTINGS.exclude?(setting) }

        before do
          # Projects first: ProjectSetting rejects a value under an ancestor that already holds the lock.
          [project, locked_project].each { |p| p.project_setting.update!(setting => false) } if on_projects
          [group, subgroup, below_locked].each { |g| g.namespace_settings.update_columns(setting => false) }
          locked_subgroup.namespace_settings.update_columns(setting => false, "lock_#{setting}" => true)
        end

        it 'does not overwrite the locked subgroup or anything below it', :aggregate_failures do
          service.cascade_for_group(group)

          expect(NamespaceSetting.where(namespace_id: subgroup.id).pick(setting)).to be(true)
          expect(NamespaceSetting.where(namespace_id: locked_subgroup.id).pick(setting)).to be(false)
          expect(NamespaceSetting.where(namespace_id: below_locked.id).pick(setting)).to be(false)
          next unless on_projects

          expect(ProjectSetting.find(project.id).read_attribute(setting)).to be(true)
          expect(ProjectSetting.find(locked_project.id).read_attribute(setting)).to be(false)
        end
      end

      context 'when the group itself is locked' do
        let(:setting_attributes) { { 'duo_auto_mode_enabled' => false } }

        it 'still cascades to its subgroups and projects', :aggregate_failures do
          subgroup.namespace_settings.update_columns(duo_auto_mode_enabled: true)
          project.project_setting.update!(duo_auto_mode_enabled: true)
          group.namespace_settings.update_columns(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)

          service.cascade_for_group(group)

          expect(NamespaceSetting.where(namespace_id: subgroup.id).pick(:duo_auto_mode_enabled)).to be(false)
          expect(ProjectSetting.find(project.id).read_attribute(:duo_auto_mode_enabled)).to be(false)
        end
      end

      context 'when an ancestor of the group is locked' do
        let_it_be_with_reload(:sub_subgroup) { create(:group, parent: subgroup) }
        let_it_be_with_reload(:subgroup_project) { create(:project, group: subgroup) }

        let(:setting_attributes) { { 'duo_auto_mode_enabled' => false } }

        it 'still cascades to the descendants of the group', :aggregate_failures do
          sub_subgroup.namespace_settings.update_columns(duo_auto_mode_enabled: true)
          subgroup_project.project_setting.update!(duo_auto_mode_enabled: true)
          group.namespace_settings.update_columns(duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true)

          service.cascade_for_group(subgroup)

          expect(NamespaceSetting.where(namespace_id: sub_subgroup.id).pick(:duo_auto_mode_enabled)).to be(false)
          expect(ProjectSetting.find(subgroup_project.id).read_attribute(:duo_auto_mode_enabled)).to be(false)
        end
      end
    end

    context 'when triggered via duo_availability = always_on on the parent group' do
      let(:setting_attributes) { { 'duo_features_enabled' => true } }

      it 'updates subgroups and projects for given group to true' do
        [group, subgroup].each { |g| g.namespace_settings.update!(duo_features_enabled: false) }
        [project].each { |p| p.project_setting.update!(duo_features_enabled: false) }

        # Simulate the attributes produced by duo_availability= "always_on"
        group.namespace_settings.duo_availability = 'always_on'
        group.namespace_settings.save!

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(true)
        expect(project.project_setting.duo_features_enabled).to be(true)
      end
    end

    context 'when only lock_duo_features_enabled changes (e.g. default_on to always_on)' do
      let(:setting_attributes) { { 'lock_duo_features_enabled' => true } }

      it 'updates subgroups with lock_duo_features_enabled but does not touch project settings' do
        [group, subgroup].each do |g|
          g.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
        end
        project.project_setting.update!(duo_features_enabled: false)

        service.cascade_for_group(group)

        [group, subgroup].each(&:reload)
        project.reload

        expect(group.namespace_settings.lock_duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.lock_duo_features_enabled).to be(true)
        # lock_duo_features_enabled is namespace-only; the raw project_settings column is not affected.
        # Note: the cascading reader returns the locked ancestor value, so we check read_attribute.
        expect(project.project_setting.read_attribute(:duo_features_enabled)).to be(false)
      end
    end

    context 'when duo_features_enabled is false' do
      let(:setting_attributes) { { duo_features_enabled: false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups and projects for given groups to false' do
        # Initialize with duo_features_enabled: true
        [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(duo_features_enabled: true) }
        [project2, project].each { |p| p.project_setting.update!(duo_features_enabled: true) }

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_features_enabled).to be(true)
        expect(group.namespace_settings.duo_features_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(false)
        expect(project2.project_setting.duo_features_enabled).to be(true)
        expect(project.project_setting.duo_features_enabled).to be(false)
      end
    end

    context 'when duo_foundational_flows_enabled is true' do
      let(:setting_attributes) { { 'duo_foundational_flows_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups and projects for given group to true' do
        # Initialize with duo_foundational_flows_enabled: false
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_foundational_flows_enabled: false)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_foundational_flows_enabled: false) }

        service.cascade_for_group(group2)
        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(group.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(project2.project_setting.duo_foundational_flows_enabled).to be(true)
        expect(project.project_setting.duo_foundational_flows_enabled).to be(true)
      end

      it 'schedules worker to sync flows' do
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
          .to receive(:perform_async).with(group.id, user.id, nil)

        service.cascade_for_group(group)
      end

      context 'when there is no current_user' do
        let(:user) { nil }

        it 'schedules worker to sync flows' do
          expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
            .to receive(:perform_async).with(group.id, nil, nil)

          service.cascade_for_group(group)
        end
      end
    end

    context 'when duo_foundational_flows_enabled is false' do
      let(:setting_attributes) { { 'duo_foundational_flows_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups and projects for given groups to false' do
        # Initialize with duo_foundational_flows_enabled: true
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_foundational_flows_enabled: true)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_foundational_flows_enabled: true) }

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(group.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(project2.project_setting.duo_foundational_flows_enabled).to be(true)
        expect(project.project_setting.duo_foundational_flows_enabled).to be(false)
      end

      it 'schedules worker to sync flows' do
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
          .to receive(:perform_async).with(group.id, user.id, nil)

        service.cascade_for_group(group)
      end
    end

    context 'when duo_scheduled_triggers_enabled is true' do
      let(:setting_attributes) { { 'duo_scheduled_triggers_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups and projects for given group to true' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_scheduled_triggers_enabled: false)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_scheduled_triggers_enabled: false) }

        service.cascade_for_group(group2)
        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(group.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(project2.project_setting.duo_scheduled_triggers_enabled).to be(true)
        expect(project.project_setting.duo_scheduled_triggers_enabled).to be(true)
      end
    end

    context 'when duo_scheduled_triggers_enabled is false' do
      let(:setting_attributes) { { 'duo_scheduled_triggers_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups and projects for given groups to false' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_scheduled_triggers_enabled: true)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_scheduled_triggers_enabled: true) }

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(group.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(project2.project_setting.duo_scheduled_triggers_enabled).to be(true)
        expect(project.project_setting.duo_scheduled_triggers_enabled).to be(false)
      end
    end

    context 'when duo_custom_flows_enabled is true' do
      let(:setting_attributes) { { 'duo_custom_flows_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_flows_enabled: false)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group.namespace_settings.duo_custom_flows_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_custom_flows_enabled).to be(true)
        expect(group2.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(project.project_setting.respond_to?(:duo_custom_flows_enabled)).to be(false)
      end
    end

    context 'when duo_custom_flows_enabled is false' do
      let(:setting_attributes) { { 'duo_custom_flows_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_flows_enabled: true)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(group2.namespace_settings.duo_custom_flows_enabled).to be(true)
      end
    end

    context 'when duo_custom_agents_enabled is true' do
      let(:setting_attributes) { { 'duo_custom_agents_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_agents_enabled: false)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group.namespace_settings.duo_custom_agents_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_custom_agents_enabled).to be(true)
        expect(group2.namespace_settings.duo_custom_agents_enabled).to be(false)
      end
    end

    context 'when duo_custom_agents_enabled is false' do
      let(:setting_attributes) { { 'duo_custom_agents_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_agents_enabled: true)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group.namespace_settings.duo_custom_agents_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_custom_agents_enabled).to be(false)
        expect(group2.namespace_settings.duo_custom_agents_enabled).to be(true)
      end
    end

    context 'when duo_external_agents_enabled is true' do
      let(:setting_attributes) { { 'duo_external_agents_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        expect(ProjectSetting).not_to receive(:for_projects)

        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_external_agents_enabled: false)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group.namespace_settings.duo_external_agents_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_external_agents_enabled).to be(true)
        expect(group2.namespace_settings.duo_external_agents_enabled).to be(false)
      end
    end

    context 'when duo_external_agents_enabled is false' do
      let(:setting_attributes) { { 'duo_external_agents_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates subgroups but not projects' do
        expect(ProjectSetting).not_to receive(:for_projects)

        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_external_agents_enabled: true)
        end

        service.cascade_for_group(group)

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group.namespace_settings.duo_external_agents_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_external_agents_enabled).to be(false)
        expect(group2.namespace_settings.duo_external_agents_enabled).to be(true)
      end
    end

    context 'when enabled_foundational_flows is provided' do
      let_it_be(:flow1) do
        create(:ai_catalog_item, :with_foundational_flow_reference, :public,
          organization: group.organization, foundational_flow_reference: 'code_review/v1')
      end

      let_it_be(:flow2) do
        create(:ai_catalog_item, :with_foundational_flow_reference, :public,
          organization: group.organization, foundational_flow_reference: 'sast_fp_detection/v1')
      end

      let(:flow_ids) { [flow1.id, flow2.id] }
      let(:flow_references) { [flow1.foundational_flow_reference, flow2.foundational_flow_reference] }
      let(:setting_attributes) { { 'enabled_foundational_flows' => flow_references } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'syncs flows for parent group, descendants, and projects' do
        service.cascade_for_group(group)

        expect(group.reload.enabled_foundational_flow_records.pluck(:catalog_item_id)).to match_array(flow_ids)
        expect(subgroup.reload.enabled_foundational_flow_records.pluck(:catalog_item_id)).to match_array(flow_ids)
        expect(project.reload.enabled_foundational_flow_records.pluck(:catalog_item_id)).to match_array(flow_ids)
      end

      it 'schedules worker to sync flows' do
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
          .to receive(:perform_async).with(group.id, user.id, flow_references)

        service.cascade_for_group(group)
      end

      it 'keeps a flow sent under its old reference' do
        item = create(:ai_catalog_item, :with_foundational_flow_reference, :public,
          organization: group.organization, foundational_flow_reference: 'resolve_dependency_bump/v1')

        described_class.new({ 'enabled_foundational_flows' => ['resolve_dependency_bump/experimental'] },
          current_user: user).cascade_for_group(group)

        expect(group.reload.enabled_foundational_flow_records.pluck(:catalog_item_id)).to eq([item.id])
      end

      it 'handles empty flow array' do
        Ai::Catalog::FoundationalFlows::SyncService.new(container: group, target_ids: [flow1.id]).execute!
        Ai::Catalog::FoundationalFlows::SyncService.new(container: subgroup, target_ids: [flow1.id]).execute!
        Ai::Catalog::FoundationalFlows::SyncService.new(container: project, target_ids: [flow1.id]).execute!

        service = described_class.new({ 'enabled_foundational_flows' => [] }, current_user: user)
        service.cascade_for_group(group)

        expect(group.reload.enabled_foundational_flow_records).to be_empty
        expect(subgroup.reload.enabled_foundational_flow_records).to be_empty
        expect(project.reload.enabled_foundational_flow_records).to be_empty
      end
    end
  end

  describe '#cascade_for_instance' do
    context 'when a group has a lock-respecting setting locked' do
      using RSpec::Parameterized::TableSyntax

      where(:setting) do
        %w[
          duo_remote_flows_enabled duo_foundational_flows_enabled duo_scheduled_triggers_enabled
          duo_code_suggestions_enabled duo_custom_agents_enabled duo_custom_flows_enabled
          duo_external_agents_enabled duo_auto_mode_enabled
          ai_governance_dap_dashboard_enabled ai_governance_external_agents_dashboard_enabled
          ai_governance_mcp_auditing_enabled
        ]
      end

      with_them do
        let(:setting_attributes) { { setting => true } }
        let(:on_projects) { described_class::GROUP_ONLY_SETTINGS.exclude?(setting) }

        before do
          [project, project2].each { |p| p.project_setting.update!(setting => false) } if on_projects
          [subgroup, group2].each { |g| g.namespace_settings.update_columns(setting => false) }
          group.namespace_settings.update_columns(setting => false, "lock_#{setting}" => true)
        end

        it 'does not overwrite the locked group or anything below it', :aggregate_failures do
          service.cascade_for_instance

          expect(NamespaceSetting.where(namespace_id: group.id).pick(setting)).to be(false)
          expect(NamespaceSetting.where(namespace_id: subgroup.id).pick(setting)).to be(false)
          expect(NamespaceSetting.where(namespace_id: group2.id).pick(setting)).to be(true)
          next unless on_projects

          expect(ProjectSetting.find(project.id).read_attribute(setting)).to be(false)
          expect(ProjectSetting.find(project2.id).read_attribute(setting)).to be(true)
        end
      end
    end

    context 'when a group has duo_auto_mode_enabled locked' do
      let(:setting_attributes) { { 'duo_auto_mode_enabled' => true, 'duo_features_enabled' => true } }

      before do
        group.namespace_settings.update_columns(
          duo_auto_mode_enabled: false, lock_duo_auto_mode_enabled: true, duo_features_enabled: false
        )
        [subgroup, group2].each do |g|
          g.namespace_settings.update_columns(duo_auto_mode_enabled: false, duo_features_enabled: false)
        end
        [project, project2].each do |p|
          p.project_setting.update!(duo_auto_mode_enabled: false, duo_features_enabled: false)
        end
      end

      it 'still writes settings without a lock to every row', :aggregate_failures do
        service.cascade_for_instance

        expect(group.namespace_settings.reload.duo_features_enabled).to be(true)
        expect(project.project_setting.reload.read_attribute(:duo_features_enabled)).to be(true)
      end

      it 'only rewrites rows whose value differs, including NULL rows', :aggregate_failures do
        subgroup2.namespace_settings.update_columns(duo_auto_mode_enabled: nil)

        recorder = ActiveRecord::QueryRecorder.new { service.cascade_for_instance }
        updates = recorder.log.grep(/\AUPDATE "(namespace|project)_settings" SET "duo_auto_mode_enabled"/)

        expect(updates).to all(include('"duo_auto_mode_enabled" IS DISTINCT FROM TRUE'))
        expect(subgroup2.namespace_settings.reload.read_attribute(:duo_auto_mode_enabled)).to be(true)
      end

      context 'when the lock-respecting update spans several sub-batches' do
        before do
          stub_const("#{described_class}::LOCK_RESPECTING_SUB_BATCH_SIZE", 1)
        end

        it 'updates every unlocked row and still skips the locked hierarchy', :aggregate_failures do
          recorder = ActiveRecord::QueryRecorder.new { service.cascade_for_instance }
          update_pattern = /\AUPDATE "(namespace|project)_settings" SET "duo_auto_mode_enabled"/

          expect(recorder.log.grep(update_pattern).size).to eq(NamespaceSetting.count + ProjectSetting.count)

          expect(group.namespace_settings.reload.duo_auto_mode_enabled).to be(false)
          expect(NamespaceSetting.where(namespace_id: subgroup.id).pick(:duo_auto_mode_enabled)).to be(false)
          expect(ProjectSetting.find(project.id).read_attribute(:duo_auto_mode_enabled)).to be(false)

          expect(group2.namespace_settings.reload.duo_auto_mode_enabled).to be(true)
          expect(subgroup2.namespace_settings.reload.duo_auto_mode_enabled).to be(true)
          expect(project2.project_setting.reload.duo_auto_mode_enabled).to be(true)
        end
      end
    end

    context 'when ai_agent_governance_enforcement is set' do
      let(:setting_attributes) { { 'ai_agent_governance_enforcement' => 2 } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'writes the value to every namespace and project, including namespaces that inherited' do
        group.namespace_settings.update_column(:ai_agent_governance_enforcement, 1)
        [project2, project].each { |p| p.project_setting.update!(ai_agent_governance_enforcement: 1) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each do |g|
          expect(g.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        end
        [project2, project].each do |p|
          expect(p.project_setting.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        end
      end
    end

    context 'when the Duo Code Review level settings change' do
      let(:setting_attributes) do
        { 'duo_code_review_depth_allowed' => true, 'duo_code_review_default_depth' => 'standard' }
      end

      it 'writes the values to every namespace and project' do
        [subgroup, group2].each do |g|
          g.namespace_settings.update!(duo_code_review_depth_allowed: false, duo_code_review_default_depth: 'lite')
        end
        [project, project2].each { |p| p.project_setting.update!(duo_code_review_default_depth: 'lite') }

        service.cascade_for_instance

        [group, subgroup, group2, subgroup2].each do |g|
          expect(NamespaceSetting.where(namespace_id: g.id)
            .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([true, 'standard'])
        end
        [project, project2].each do |p|
          expect(ProjectSetting.where(project_id: p.id)
            .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([true, 'standard'])
        end
      end
    end

    context 'when standard reviews are turned off' do
      let(:setting_attributes) { { 'duo_code_review_depth_allowed' => false } }

      it 'also resets a Standard default to Lite in every namespace and project' do
        [subgroup, group2].each do |g|
          g.namespace_settings.update!(duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'standard')
        end
        [project, project2].each { |p| p.project_setting.update!(duo_code_review_default_depth: 'standard') }

        service.cascade_for_instance

        [subgroup, group2].each do |g|
          expect(NamespaceSetting.where(namespace_id: g.id)
            .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([false, 'lite'])
        end
        [project, project2].each do |p|
          expect(ProjectSetting.where(project_id: p.id)
            .pick(:duo_code_review_depth_allowed, :duo_code_review_default_depth)).to eq([false, 'lite'])
        end
      end
    end

    context 'when triggered via duo_availability = always_on on the application setting' do
      # always_on sets both duo_features_enabled and lock_duo_features_enabled to true
      let(:setting_attributes) { { 'duo_features_enabled' => true, 'lock_duo_features_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups and subgroups to duo_features_enabled: true and lock_duo_features_enabled: true' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_features_enabled: false) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_features_enabled).to be(true)
        expect(group.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(true)
        expect(group2.namespace_settings.lock_duo_features_enabled).to be(true)
        expect(group.namespace_settings.lock_duo_features_enabled).to be(true)
        expect(project2.project_setting.duo_features_enabled).to be(true)
        expect(project.project_setting.duo_features_enabled).to be(true)
      end
    end

    context 'when duo_features_enabled is true' do
      let(:setting_attributes) { { 'duo_features_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        # Initialize with duo_features_enabled: false
        [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(duo_features_enabled: false) }
        [project2, project].each { |p| p.project_setting.update!(duo_features_enabled: false) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_features_enabled).to be(true)
        expect(group.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_features_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(true)
        expect(project2.project_setting.duo_features_enabled).to be(true)
        expect(project.project_setting.duo_features_enabled).to be(true)
      end
    end

    context 'when duo_features_enabled is false' do
      let(:setting_attributes) { { 'duo_features_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        # Initialize with duo_features_enabled: true
        [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(duo_features_enabled: true) }
        [project2, project].each { |p| p.project_setting.update!(duo_features_enabled: true) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_features_enabled).to be(false)
        expect(group.namespace_settings.duo_features_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_features_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_features_enabled).to be(false)
        expect(project2.project_setting.duo_features_enabled).to be(false)
        expect(project.project_setting.duo_features_enabled).to be(false)
      end
    end

    context 'when ai_governance_enabled is true' do
      let(:setting_attributes) { { 'ai_governance_enabled' => true } }

      it 'updates all root groups, subgroups, and projects' do
        [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(ai_governance_enabled: false) }
        [project2, project].each { |p| p.project_setting.update!(ai_governance_enabled: false) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.ai_governance_enabled).to be(true)
        expect(group.namespace_settings.ai_governance_enabled).to be(true)
        expect(subgroup2.namespace_settings.ai_governance_enabled).to be(true)
        expect(subgroup.namespace_settings.ai_governance_enabled).to be(true)
        expect(project2.project_setting.ai_governance_enabled).to be(true)
        expect(project.project_setting.ai_governance_enabled).to be(true)
      end
    end

    %w[
      ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled
    ].each do |setting_name|
      context "when #{setting_name} is true" do
        let(:setting_attributes) { { setting_name => true } }

        it 'updates all root groups, subgroups, and projects' do
          [group2, subgroup2, group, subgroup].each { |g| g.namespace_settings.update!(setting_name => false) }
          [project2, project].each { |p| p.project_setting.update!(setting_name => false) }

          service.cascade_for_instance

          [group2, subgroup2, group, subgroup].each(&:reload)
          [project2, project].each(&:reload)

          [group2, group, subgroup2, subgroup].each do |g|
            expect(g.namespace_settings.public_send(setting_name)).to be(true)
          end

          [project2, project].each do |p|
            expect(p.project_setting.public_send(setting_name)).to be(true)
          end
        end
      end
    end

    context 'when duo_foundational_flows_enabled is true' do
      let(:setting_attributes) { { 'duo_foundational_flows_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        # Initialize with duo_foundational_flows_enabled: false
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_foundational_flows_enabled: false)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_foundational_flows_enabled: false) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(group.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_foundational_flows_enabled).to be(true)
        expect(project2.project_setting.duo_foundational_flows_enabled).to be(true)
        expect(project.project_setting.duo_foundational_flows_enabled).to be(true)
      end
    end

    context 'when duo_foundational_flows_enabled is false' do
      let(:setting_attributes) { { 'duo_foundational_flows_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        # Initialize with duo_foundational_flows_enabled: true
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_foundational_flows_enabled: true)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_foundational_flows_enabled: true) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(group.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_foundational_flows_enabled).to be(false)
        expect(project2.project_setting.duo_foundational_flows_enabled).to be(false)
        expect(project.project_setting.duo_foundational_flows_enabled).to be(false)
      end
    end

    context 'when duo_scheduled_triggers_enabled is true' do
      let(:setting_attributes) { { 'duo_scheduled_triggers_enabled' => true } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_scheduled_triggers_enabled: false)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_scheduled_triggers_enabled: false) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(group.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(subgroup2.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(subgroup.namespace_settings.duo_scheduled_triggers_enabled).to be(true)
        expect(project2.project_setting.duo_scheduled_triggers_enabled).to be(true)
        expect(project.project_setting.duo_scheduled_triggers_enabled).to be(true)
      end
    end

    context 'when duo_scheduled_triggers_enabled is false' do
      let(:setting_attributes) { { 'duo_scheduled_triggers_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all root groups, subgroups, and projects' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_scheduled_triggers_enabled: true)
        end
        [project2, project].each { |p| p.project_setting.update!(duo_scheduled_triggers_enabled: true) }

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)
        [project2, project].each(&:reload)

        expect(group2.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(group.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_scheduled_triggers_enabled).to be(false)
        expect(project2.project_setting.duo_scheduled_triggers_enabled).to be(false)
        expect(project.project_setting.duo_scheduled_triggers_enabled).to be(false)
      end
    end

    context 'when duo_custom_flows_enabled is false' do
      let(:setting_attributes) { { 'duo_custom_flows_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all namespace settings but not project settings' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_flows_enabled: true)
        end

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group2.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(group.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_custom_flows_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_custom_flows_enabled).to be(false)
      end
    end

    context 'when duo_custom_agents_enabled is false' do
      let(:setting_attributes) { { 'duo_custom_agents_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all namespace settings but not project settings' do
        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_custom_agents_enabled: true)
        end

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group2.namespace_settings.duo_custom_agents_enabled).to be(false)
        expect(group.namespace_settings.duo_custom_agents_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_custom_agents_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_custom_agents_enabled).to be(false)
      end
    end

    context 'when duo_external_agents_enabled is false' do
      let(:setting_attributes) { { 'duo_external_agents_enabled' => false } }

      subject(:service) { described_class.new(setting_attributes, current_user: user) }

      it 'updates all namespace settings but not project settings' do
        expect(ProjectSetting).not_to receive(:each_batch)

        [group2, subgroup2, group, subgroup].each do |g|
          g.namespace_settings.update!(duo_external_agents_enabled: true)
        end

        service.cascade_for_instance

        [group2, subgroup2, group, subgroup].each(&:reload)

        expect(group2.namespace_settings.duo_external_agents_enabled).to be(false)
        expect(group.namespace_settings.duo_external_agents_enabled).to be(false)
        expect(subgroup2.namespace_settings.duo_external_agents_enabled).to be(false)
        expect(subgroup.namespace_settings.duo_external_agents_enabled).to be(false)
      end
    end
  end
end
