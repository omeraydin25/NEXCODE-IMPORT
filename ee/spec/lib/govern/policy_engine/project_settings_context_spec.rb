# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ProjectSettingsContext, feature_category: :security_policy_management do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) do
    create(:project, group: group, visibility_level: Gitlab::VisibilityLevel::PRIVATE)
  end

  let_it_be(:actor) { create(:user) }

  subject(:context) do
    described_class.build(project: project, trigger: 'project.before_settings_update', actor: actor)
  end

  it 'carries the envelope and scope dimensions the scope rego reads' do
    expect(context['schema_version']).to eq('1-0-1')
    expect(context['trigger']).to eq('project.before_settings_update')
    expect(context['actor']).to eq("users/#{actor.id}")
    expect(context['organization']).to eq('id' => "organizations/#{project.organization_id}")
    expect(context['groups']).to eq([group.id])
    expect(context['compliance_frameworks']).to eq([])
    expect(context.dig('project', 'id')).to eq(project.id)
    expect(context.dig('project', 'personal')).to be(false)
    expect(context.dig('project', 'archived')).to be(false)
  end

  describe '.settings_for' do
    it 'returns the settings map of the full document' do
      expect(described_class.settings_for(project)).to eq(context.dig('project', 'settings'))
    end
  end

  describe 'the derived archived state' do
    # The preload specs need a subgroup: a top-level group answers the
    # ancestor check off the plain namespace_settings row, so they would
    # pass without the inherited-settings preload.
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup) }

    it 'reports true for a project archived through an ancestor group' do
      group.update!(archived: true)

      expect(context.dig('project', 'archived')).to be(true)
    end

    it 'reports false for a project that only awaits deletion, which GitLab does not treat as archived' do
      deleting_project = create(:project, :archived, :aimed_for_deletion, group: group)

      deleting_context = described_class.build(
        project: deleting_project, trigger: 'project.before_settings_update', actor: actor)

      expect(deleting_context.dig('project', 'archived')).to be(false)
    end

    it 'reads the state off the batch preloads without a per-project archived query' do
      group.update!(archived: true)
      preloaded = Project.id_in(subgroup_project.id).preload(*described_class::PRELOAD_ASSOCIATIONS).first

      queries = ActiveRecord::QueryRecorder.new do
        expect(preloaded.self_or_ancestors_archived?).to be(true)
      end

      expect(queries.count).to eq(0)
    end

    it 'reads the deletion schedule off the batch preloads for a project archived on its own row' do
      archived_project = create(:project, :archived, group: subgroup)
      # Reach the deletion-schedule read directly: the modern state machine
      # marks the namespace without the legacy marked_for_deletion_at column.
      archived_project.project_namespace.update_column(:state, Namespace.states[:deletion_scheduled])
      archived_project.project_namespace.namespace_details.update_column(:deletion_scheduled_at, Time.current)
      preloaded = Project.id_in(archived_project.id).preload(*described_class::PRELOAD_ASSOCIATIONS).first

      queries = ActiveRecord::QueryRecorder.new do
        expect(preloaded.self_or_ancestors_archived?).to be(false)
      end

      expect(queries.count).to eq(0)
    end

    it 'keeps the archived read off the database when build runs on a preloaded project' do
      group.update!(archived: true)
      preloaded = Project.id_in(subgroup_project.id).preload(*described_class::PRELOAD_ASSOCIATIONS).first

      document = nil
      queries = ActiveRecord::QueryRecorder.new do
        document = described_class.build(
          project: preloaded, trigger: 'project.before_settings_update', actor: actor)
      end

      expect(document.dig('project', 'archived')).to be(true)
      # build still runs per-call queries nothing can preload, such as the
      # group-ancestor CTE, so the assertion pins the archived read alone.
      expect(queries.log).not_to include(a_string_matching(/namespace_settings/))
    end
  end

  it 'maps raw scalar settings by catalog key' do
    settings = context.dig('project', 'settings')

    expect(settings['visibility']).to eq('private')
    expect(settings['request_access_enabled']).to eq(project.read_attribute(:request_access_enabled))
    expect(settings['squash_option']).to eq(project.project_setting.squash_option)
    expect(settings['keep_latest_artifact']).to eq(project.ci_cd_settings.read_attribute(:keep_latest_artifact))
    expect(settings['merge_requests_access_level']).to eq('enabled')
  end

  # Once the settings catalog of
  # https://gitlab.com/gitlab-org/gitlab/-/work_items/630152 ships, this
  # pinned list becomes a comparison against the catalog.
  it 'emits exactly the governable project settings' do
    stub_licensed_features(secret_push_protection: true)

    expect(context.dig('project', 'settings').keys).to match_array(%w[
      visibility request_access_enabled only_allow_merge_if_pipeline_succeeds
      only_allow_merge_if_all_discussions_are_resolved remove_source_branch_after_merge
      squash_option allow_author_approval allow_committer_approval
      allow_overrides_to_approver_list_per_merge_request retain_approvals_on_push
      keep_latest_artifact allow_fork_pipelines_to_run_in_parent_project
      pipeline_variables_minimum_override_role merge_requests_access_level
      builds_access_level forking_access_level secret_push_protection_enabled
    ])
  end

  it 'omits license-gated settings the tier does not license, even though the row exists' do
    stub_licensed_features(secret_push_protection: false)

    expect(project.security_setting).to be_present
    expect(context.dig('project', 'settings')).not_to have_key('secret_push_protection_enabled')
  end

  it 'reads license-gated settings from the column default when the storage row is absent' do
    stub_licensed_features(secret_push_protection: true)
    # Projects that predate the row-creating callback can lack the row.
    allow(project).to receive(:security_setting).and_return(nil)

    expect(context.dig('project', 'settings', 'secret_push_protection_enabled')).to be(false)
  end

  describe 'secret_push_protection_enabled with a secret detection scan profile attached' do
    let(:profile) { create(:security_scan_profile, namespace: group, scan_type: :secret_detection) }

    before do
      stub_licensed_features(secret_push_protection: true, security_scan_profiles: true)
      project.security_setting.update!(secret_push_protection_enabled: false)
      create(:security_scan_profile_project, project: project, scan_profile: profile)
    end

    it 'reports secret push protection on when the profile has a git push trigger' do
      create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :git_push_event)

      expect(context.dig('project', 'settings', 'secret_push_protection_enabled')).to be(true)
    end

    it 'reports the project setting when the profile has no git push trigger' do
      expect(context.dig('project', 'settings', 'secret_push_protection_enabled')).to be(false)
    end

    it 'reads the profile from the preloaded associations' do
      create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :git_push_event)
      preloaded = Project.id_in(project.id).preload(*described_class::PRELOAD_ASSOCIATIONS).first

      settings = nil
      recorder = ActiveRecord::QueryRecorder.new { settings = described_class.settings_for(preloaded) }

      expect(settings['secret_push_protection_enabled']).to be(true)
      expect(recorder.log.join).not_to include('security_scan_profiles')
    end
  end

  it 'omits squash_option when its column is NULL' do
    project.project_setting.update!(squash_option: nil)

    expect(context.dig('project', 'settings')).not_to have_key('squash_option')
  end

  it 'keeps a NULL remove_source_branch_after_merge, which the schema models as nullable' do
    project.update_column(:remove_source_branch_after_merge, nil)

    expect(context.dig('project', 'settings')).to have_key('remove_source_branch_after_merge')
    expect(context.dig('project', 'settings', 'remove_source_branch_after_merge')).to be_nil
  end

  it 'omits the CI/CD and feature families when their storage rows are absent' do
    allow(project).to receive_messages(ci_cd_settings: nil, project_feature: nil)

    settings = context.dig('project', 'settings')

    expect(settings).not_to have_key('keep_latest_artifact')
    expect(settings).not_to have_key('merge_requests_access_level')
  end

  it 'reports no groups for a personal project' do
    personal_project = create(:project)

    personal_context = described_class.build(project: personal_project,
      trigger: 'project.before_settings_update', actor: actor)

    expect(personal_context['groups']).to eq([])
    expect(personal_context.dig('project', 'personal')).to be(true)
  end

  describe 'the MR-approval family' do
    it 'reads the OWN columns even when an instance-level prevention would win at resolution time' do
      stub_licensed_features(admin_merge_request_approvers_rules: true)
      stub_ee_application_setting(prevent_merge_requests_author_approval: true)
      project.update_column(:merge_requests_author_approval, true)

      # Compliance runs against the stored value, so a project that is
      # compliant only through an upper level still gets converged.
      expect(context.dig('project', 'settings', 'allow_author_approval')).to be(true)
    end

    it 'inverts the disable-term columns into allow-terms' do
      project.update_column(:merge_requests_disable_committers_approval, true)

      expect(context.dig('project', 'settings', 'allow_committer_approval')).to be(false)
    end

    it 'reads a NULL column as no restriction, so both entry kinds allow' do
      project.update_column(:merge_requests_author_approval, nil)
      project.update_column(:merge_requests_disable_committers_approval, nil)

      settings = context.dig('project', 'settings')

      expect(settings['allow_author_approval']).to be(true)
      expect(settings['allow_committer_approval']).to be(true)
    end
  end

  it 'validates against the GLAZ project settings context schema' do
    # The fixture is a vendored copy of glaz:govern:context:project_settings:1-0-1
    # (crates/glaz-govern/src/schemas/), so the spec needs no GLAZ checkout.
    schema = JSONSchemer.schema(
      Rails.root.join('ee/spec/fixtures/govern/project_settings_context_schema.json'))
    errors = schema.validate(Gitlab::Json::SafeParser.parse(context.to_json))
      .map { |e| e.fetch('error') }

    expect(errors).to be_empty
  end
end
