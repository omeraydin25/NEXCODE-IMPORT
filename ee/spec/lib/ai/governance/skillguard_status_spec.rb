# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::SkillguardStatus, feature_category: :ai_abstraction_layer do
  # On, so the contexts that turn the business logic flow's gates off show SkillGuard does not depend on them.
  include_context 'with bl_security enabled for the instance'

  let_it_be(:reference) { 'skillguard_scan/v1' }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project) }

  let_it_be(:owner) { create(:user, owner_of: group) }
  let_it_be(:maintainer) { create(:user, maintainer_of: group) }
  let_it_be(:developer) { create(:user, developer_of: group) }

  let_it_be(:skillguard_item) do
    create(:ai_catalog_item, :with_foundational_flow_reference, foundational_flow_reference: reference)
  end

  let_it_be(:other_flow_item) do
    create(:ai_catalog_item, :with_foundational_flow_reference, foundational_flow_reference: 'code_review/v1')
  end

  let(:user) { owner }

  subject(:status) { described_class.new(container, user) }

  before do
    stub_licensed_features(ai_features: true, security_scan_profiles: true)
  end

  def enable_for_group(item = skillguard_item)
    create(:ai_catalog_enabled_foundational_flow, :for_namespace, namespace: group, catalog_item: item)
  end

  def select_for_project(item)
    create(:ai_catalog_enabled_foundational_flow, :for_project, project: project, catalog_item: item)
  end

  def attach_profile(*target_projects, namespace: group, trigger: true)
    profile = create(:security_scan_profile, scan_type: :skillguard, namespace: namespace)
    create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :default_branch_pipeline) if trigger
    target_projects.each { |target| create(:security_scan_profile_project, scan_profile: profile, project: target) }
    profile
  end

  # @note A status from a stored scan has its build; attaching the profile writes one without.
  def create_scan_status(target_project, analyzer_type: :skillguard, from_scan: true, status: :success)
    create(:analyzer_project_status, analyzer_type, project: target_project, status: status,
      build: (create(:ci_build, project: target_project) if from_scan))
  end

  shared_examples 'a SkillGuard status for the top-level group' do
    describe '#licensed?' do
      it { expect(status.licensed?).to be(true) }

      it 'is false without an AI license' do
        stub_licensed_features(ai_features: false)

        expect(status.licensed?).to be(false)
      end
    end

    describe '#available?' do
      it { expect(status.available?).to be(true) }

      it 'is false without an AI license' do
        stub_licensed_features(ai_features: false)

        expect(status.available?).to be(false)
      end

      it 'is false when the SkillGuard flow is not registered' do
        allow(::Ai::Catalog::FoundationalFlow).to receive(:skillguard_scan_v1).and_return(nil)

        expect(status.available?).to be(false)
      end

      context 'when the skillguard_scan_flow flag is off' do
        before do
          stub_feature_flags(skillguard_scan_flow: false)
        end

        it 'is not offered although the group is licensed', :aggregate_failures do
          expect(status.licensed?).to be(true)
          expect(status.available?).to be(false)
        end
      end

      context 'when the skillguard_analyzer flag is off' do
        before do
          stub_feature_flags(skillguard_analyzer: false)
        end

        it 'is not offered, since SkillGuard scan profiles are hidden' do
          expect(status.available?).to be(false)
        end
      end

      context 'when the business logic security flow is off' do
        before do
          stub_feature_flags(agentic_analyzer_security_ingestion: false)
        end

        it 'is offered, since SkillGuard scans are ingested under its own flag' do
          expect(status.available?).to be(true)
        end
      end

      context 'when GitLab has not enabled the business logic security flow for the instance' do
        let(:bl_security_enabled_for_instance) { false }

        it 'is offered on Self-Managed' do
          expect(status.available?).to be(true)
        end
      end
    end

    describe '#can_configure?' do
      it 'is true for a user who can attach scan profiles' do
        expect(described_class.new(container, maintainer).can_configure?).to be(true)
      end

      it 'is false for a developer' do
        expect(described_class.new(container, developer).can_configure?).to be(false)
      end

      it 'is false without the security scan profiles license' do
        stub_licensed_features(ai_features: true, security_scan_profiles: false)

        expect(described_class.new(container, maintainer).can_configure?).to be(false)
      end
    end

    describe '#can_enable?' do
      it 'is true for an owner of the top-level group' do
        expect(status.can_enable?).to be(true)
      end

      context 'when the user is not an Owner of the top-level group' do
        let(:user) { maintainer }

        it { expect(status.can_enable?).to be(false) }
      end
    end

    describe '#settings_path' do
      it 'is the general settings of the top-level group on Self-Managed' do
        expect(status.settings_path).to eq("/groups/#{group.full_path}/-/edit#js-gitlab-duo-settings")
      end

      context 'on GitLab.com' do
        before do
          stub_saas_features(gitlab_com_subscriptions: true)
        end

        it 'is the GitLab Duo configuration of the top-level group' do
          expect(status.settings_path).to eq("/groups/#{group.full_path}/-/settings/gitlab_duo/configuration")
        end
      end
    end
  end

  context 'with a group' do
    let(:container) { group }

    it_behaves_like 'a SkillGuard status for the top-level group'

    describe '#enabled?' do
      it 'is false when SkillGuard is not among the selected flows' do
        enable_for_group(other_flow_item)

        expect(status.enabled?).to be(false)
      end

      it 'is true when SkillGuard is among the selected flows' do
        enable_for_group

        expect(status.enabled?).to be(true)
      end

      it 'is false when foundational flows are off for the group' do
        enable_for_group
        group.namespace_settings.update!(duo_foundational_flows_enabled: false)

        expect(status.enabled?).to be(false)
      end

      it 'is false when SkillGuard is not available' do
        enable_for_group
        stub_licensed_features(ai_features: false)

        expect(status.enabled?).to be(false)
      end
    end

    describe '#disabled_by_project?' do
      it 'is false, since only a project dashboard has project settings' do
        expect(status.disabled_by_project?).to be(false)
      end
    end

    describe '#configured?' do
      it 'is false when the group has no SkillGuard scan profile' do
        expect(status.configured?).to be(false)
      end

      it 'is false when the SkillGuard profile is attached to no project' do
        attach_profile

        expect(status.configured?).to be(false)
      end

      it 'is true when the SkillGuard profile is attached to a project of a subgroup' do
        attach_profile(subgroup_project)

        expect(status.configured?).to be(true)
      end

      it 'is false when the SkillGuard profile has no default-branch pipeline trigger' do
        attach_profile(subgroup_project, trigger: false)

        expect(status.configured?).to be(false)
      end

      it 'is false when the only attached project is archived' do
        attach_profile(project)
        Security::ScanProfileProject.update_archived_for([project.id], archived: true)

        expect(status.configured?).to be(false)
      end

      it 'is false when the SkillGuard profile was deleted' do
        attach_profile(project).update!(deleted_at: Time.current)

        expect(status.configured?).to be(false)
      end

      it 'is false when only another scanner has a profile attached' do
        create(:security_scan_profile_project, scan_profile: create(:security_scan_profile, namespace: group),
          project: project)

        expect(status.configured?).to be(false)
      end

      it 'is false when SkillGuard is not available' do
        attach_profile(project)
        stub_feature_flags(skillguard_analyzer: false)

        expect(status.configured?).to be(false)
      end

      it 'is false without the security scan profiles license' do
        attach_profile(project)
        stub_licensed_features(ai_features: true, security_scan_profiles: false)

        expect(status.configured?).to be(false)
      end
    end

    describe '#configure_path' do
      it 'is the SkillGuard page of the group Security configuration' do
        expect(status.configure_path).to eq("/groups/#{group.full_path}/-/security/configuration#/scanners/SKILLGUARD")
      end
    end

    describe '#scanned?' do
      let(:group_flow) { skillguard_item }

      before do
        enable_for_group(group_flow)
        attach_profile(project, subgroup_project)
      end

      it 'is true when a SkillGuard scan stored a report in a project of a subgroup' do
        create_scan_status(subgroup_project)

        expect(status.scanned?).to be(true)
      end

      it 'is false when the only SkillGuard scan failed' do
        create_scan_status(project, status: :failed)

        expect(status.scanned?).to be(false)
      end

      it 'is false when the scanned project has no SkillGuard profile attached' do
        create_scan_status(create(:project, group: group))

        expect(status.scanned?).to be(false)
      end

      it 'is false when SkillGuard statuses only come from attaching the profile' do
        create_scan_status(project, from_scan: false)

        expect(status.scanned?).to be(false)
      end

      it 'is false when only another analyzer scanned' do
        create_scan_status(project, analyzer_type: :sast)

        expect(status.scanned?).to be(false)
      end

      it 'is false when SkillGuard only scanned outside the group' do
        create_scan_status(other_project)

        expect(status.scanned?).to be(false)
      end

      it 'is false when foundational flows are off for the top-level group, since no project can scan' do
        create_scan_status(subgroup_project)
        group.namespace_settings.update!(duo_foundational_flows_availability: false)

        expect(status.scanned?).to be(false)
      end

      context 'when only a subgroup selects SkillGuard' do
        let(:group_flow) { other_flow_item }

        before do
          create(:ai_catalog_enabled_foundational_flow, :for_namespace, namespace: subgroup,
            catalog_item: skillguard_item)
        end

        it 'is true when a project with the profile stored a report, since it scans on the subgroup selection' do
          create_scan_status(subgroup_project)

          expect(status.enabled?).to be(false)
          expect(status.scanned?).to be(true)
        end

        it 'is false before any project stored a report' do
          expect(status.scanned?).to be(false)
        end
      end
    end

    describe '#scan_failed?' do
      let(:group_flow) { skillguard_item }

      before do
        enable_for_group(group_flow)
        attach_profile(project, subgroup_project)
      end

      it 'is true when a SkillGuard scan failed and none stored a report' do
        create_scan_status(subgroup_project, status: :failed)

        expect(status.scan_failed?).to be(true)
      end

      it 'is false when another project of the group stored a report, since the group has scanned' do
        create_scan_status(project, status: :failed)
        create_scan_status(subgroup_project)

        expect(status.scan_failed?).to be(false)
      end

      it 'is false when the failed status only comes from attaching the profile' do
        create_scan_status(project, status: :failed, from_scan: false)

        expect(status.scan_failed?).to be(false)
      end

      it 'is false when the failed project has no SkillGuard profile attached' do
        create_scan_status(create(:project, group: group), status: :failed)

        expect(status.scan_failed?).to be(false)
      end

      it 'is false when only another analyzer failed' do
        create_scan_status(project, analyzer_type: :sast, status: :failed)

        expect(status.scan_failed?).to be(false)
      end

      it 'is false when SkillGuard only failed outside the group' do
        create_scan_status(other_project, status: :failed)

        expect(status.scan_failed?).to be(false)
      end

      it 'is false when foundational flows are off for the top-level group, since no project can scan' do
        create_scan_status(subgroup_project, status: :failed)
        group.namespace_settings.update!(duo_foundational_flows_availability: false)

        expect(status.scan_failed?).to be(false)
      end

      context 'when only a subgroup selects SkillGuard' do
        let(:group_flow) { other_flow_item }

        it 'is true when a scan failed' do
          create_scan_status(subgroup_project, status: :failed)

          expect(status.scan_failed?).to be(true)
        end
      end
    end

    describe '#to_h after a scan' do
      before do
        enable_for_group
        attach_profile(project)
      end

      it 'reports SkillGuard off, not scanned, when the group turns foundational flows off after a clean scan' do
        create_scan_status(project)
        group.namespace_settings.update!(duo_foundational_flows_availability: false)

        expect(status.to_h).to include(configured: true, enabled: false, scanned: false, scan_failed: false)
      end

      it 'reports the stored clean scan while SkillGuard is on for the group' do
        create_scan_status(project)

        expect(status.to_h).to include(configured: true, enabled: true, scanned: true, scan_failed: false)
      end

      it 'reports a failed scan while SkillGuard is on for the group' do
        create_scan_status(project, status: :failed)

        expect(status.to_h).to include(configured: true, enabled: true, scanned: false, scan_failed: true)
      end
    end

    describe '#can_enable_project?' do
      it { expect(status.can_enable_project?).to be(false) }
    end

    describe '#project_settings_path' do
      it { expect(status.project_settings_path).to be_nil }
    end
  end

  context 'with a project' do
    let(:container) { project }

    it_behaves_like 'a SkillGuard status for the top-level group'

    context 'when the user owns the project but not the group' do
      let(:user) { create(:user, owner_of: project) }

      it 'cannot enable SkillGuard, since only the top-level group picks flows' do
        expect(status.can_enable?).to be(false)
      end
    end

    describe '#enabled?' do
      it 'is true when the group selected SkillGuard' do
        enable_for_group

        expect(status.enabled?).to be(true)
      end

      it 'is false when no flow is selected' do
        expect(status.enabled?).to be(false)
      end

      it 'is false when the project selects its own flows without SkillGuard' do
        enable_for_group
        select_for_project(other_flow_item)

        expect(status.enabled?).to be(false)
      end

      it 'is false when foundational flows are off for the project' do
        enable_for_group
        project.project_setting.update!(duo_foundational_flows_enabled: false)

        expect(status.enabled?).to be(false)
      end
    end

    describe '#disabled_by_project?' do
      it 'is false when the group did not select SkillGuard' do
        expect(status.disabled_by_project?).to be(false)
      end

      context 'when the group selected SkillGuard' do
        before do
          enable_for_group
        end

        it 'is false when the project inherits the selection' do
          expect(status.disabled_by_project?).to be(false)
        end

        it 'is true when foundational flows are off for the project' do
          project.project_setting.update!(duo_foundational_flows_enabled: false)

          expect(status.disabled_by_project?).to be(true)
        end

        it 'is true when the project selects its own flows without SkillGuard' do
          select_for_project(other_flow_item)

          expect(status.disabled_by_project?).to be(true)
        end

        it 'is false when SkillGuard is not available' do
          project.project_setting.update!(duo_foundational_flows_enabled: false)
          stub_feature_flags(skillguard_scan_flow: false)

          expect(status.disabled_by_project?).to be(false)
        end
      end
    end

    describe '#project_fixable?' do
      before do
        enable_for_group
      end

      it 'is true when the project turned its own foundational flows off' do
        project.project_setting.update!(duo_foundational_flows_enabled: false)

        expect(status.project_fixable?).to be(true)
      end

      it 'is false when the top-level group locks the toggle on, since SkillGuard is then on for the project' do
        project.project_setting.update!(duo_foundational_flows_enabled: false)
        group.namespace_settings.update!(lock_duo_foundational_flows_enabled: true)
        project.reload # the project setting memoizes its lock lookup

        expect(status.project_fixable?).to be(false)
      end

      it 'is false when the project selection lacks SkillGuard, since a project has no flow picker' do
        select_for_project(other_flow_item)

        expect(status.project_fixable?).to be(false)
      end

      it 'is false when the toggle is off and the selection lacks SkillGuard, since the toggle alone keeps it off' do
        project.project_setting.update!(duo_foundational_flows_enabled: false)
        select_for_project(other_flow_item)

        expect(status.project_fixable?).to be(false)
      end

      it 'is false when a subgroup above the project locks the toggle off' do
        locked_subgroup = create(:group, parent: group)
        locked_subgroup.namespace_settings.update!(duo_foundational_flows_enabled: false,
          lock_duo_foundational_flows_enabled: true)
        locked_project = create(:project, group: locked_subgroup)

        expect(described_class.new(locked_project, user).project_fixable?).to be(false)
      end

      it 'is false when SkillGuard is on for the project' do
        expect(status.project_fixable?).to be(false)
      end
    end

    describe '#configured?' do
      it 'is true when the SkillGuard profile is attached to the project' do
        attach_profile(project)

        expect(status.configured?).to be(true)
      end

      it 'is false when the attached SkillGuard profile has no default-branch pipeline trigger' do
        attach_profile(project, trigger: false)

        expect(status.configured?).to be(false)
      end

      it 'is false when the SkillGuard profile is only attached to another project of the group' do
        attach_profile(subgroup_project)

        expect(status.configured?).to be(false)
      end
    end

    describe '#configure_path' do
      it 'is the Security configuration of the project' do
        expect(status.configure_path).to eq("/#{project.full_path}/-/security/configuration")
      end
    end

    describe '#scanned?' do
      it 'is false while SkillGuard is not set up, without querying analyzer statuses' do
        enable_for_group
        create_scan_status(project)

        expect(::Security::AnalyzerProjectStatus).not_to receive(:by_projects)
        expect(status.scanned?).to be(false)
      end

      it 'is false while the SkillGuard flow is off' do
        attach_profile(project)
        create_scan_status(project)

        expect(status.scanned?).to be(false)
      end

      context 'when SkillGuard is set up and its flow is on' do
        before do
          enable_for_group
          attach_profile(project)
        end

        it 'is true when a SkillGuard scan stored a report for the project' do
          create_scan_status(project)

          expect(status.scanned?).to be(true)
        end

        it 'is false when SkillGuard only scanned another project of the group' do
          create_scan_status(subgroup_project)

          expect(status.scanned?).to be(false)
        end

        it 'is false when the SkillGuard status only comes from attaching the profile' do
          create_scan_status(project, from_scan: false)

          expect(status.scanned?).to be(false)
        end
      end
    end

    describe '#scan_failed?' do
      it 'is false while SkillGuard is not set up, without querying analyzer statuses' do
        enable_for_group
        create_scan_status(project, status: :failed)

        expect(::Security::AnalyzerProjectStatus).not_to receive(:by_projects)
        expect(status.scan_failed?).to be(false)
      end

      it 'is false while the SkillGuard flow is off' do
        attach_profile(project)
        create_scan_status(project, status: :failed)

        expect(status.scan_failed?).to be(false)
      end

      context 'when SkillGuard is set up and its flow is on' do
        before do
          enable_for_group
          attach_profile(project)
        end

        it 'is true when the latest SkillGuard scan of the project failed' do
          create_scan_status(project, status: :failed)

          expect(status.scan_failed?).to be(true)
        end

        it 'is false when the latest SkillGuard scan stored a report' do
          create_scan_status(project)

          expect(status.scan_failed?).to be(false)
        end

        it 'is false before the first scan' do
          expect(status.scan_failed?).to be(false)
        end

        it 'is false when SkillGuard only failed in another project of the group' do
          create_scan_status(subgroup_project, status: :failed)

          expect(status.scan_failed?).to be(false)
        end
      end
    end

    describe '#can_enable_project?' do
      it 'is true for a user who can update the project GitLab Duo settings' do
        expect(described_class.new(project, maintainer).can_enable_project?).to be(true)
      end

      it 'is false for a developer' do
        expect(described_class.new(project, developer).can_enable_project?).to be(false)
      end
    end

    describe '#project_settings_path' do
      it 'is the GitLab Duo section of the project settings' do
        expect(status.project_settings_path).to eq("/#{project.full_path}/edit#js-gitlab-duo-settings")
      end
    end
  end

  describe '#to_h' do
    let(:container) { project }

    it 'returns every field the SkillGuard card reads' do
      enable_for_group
      attach_profile(project)
      create_scan_status(project)

      expect(status.to_h).to eq(
        licensed: true,
        available: true,
        configured: true,
        can_configure: true,
        configure_path: "/#{project.full_path}/-/security/configuration",
        enabled: true,
        disabled_by_project: false,
        project_fixable: false,
        scanned: true,
        scan_failed: false,
        can_enable: true,
        settings_path: "/groups/#{group.full_path}/-/edit#js-gitlab-duo-settings",
        can_enable_project: true,
        project_settings_path: "/#{project.full_path}/edit#js-gitlab-duo-settings"
      )
    end

    it 'reports nothing set up, enabled or scanned when SkillGuard is not licensed' do
      enable_for_group
      attach_profile(project)
      create_scan_status(project)
      stub_licensed_features(ai_features: false, security_scan_profiles: true)

      expect(status.to_h).to include(
        licensed: false, available: false, configured: false, enabled: false, disabled_by_project: false,
        scanned: false, scan_failed: false
      )
    end

    it 'reports a failed scan, not a scanned one, when the latest SkillGuard scan failed' do
      enable_for_group
      attach_profile(project)
      create_scan_status(project, status: :failed)

      expect(status.to_h).to include(configured: true, enabled: true, scanned: false, scan_failed: true)
    end
  end
end
