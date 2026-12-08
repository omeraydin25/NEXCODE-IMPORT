# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project governSettingsPreview', feature_category: :security_policy_management do
  include GraphqlHelpers
  include Govern::FakeGlazEngineHelpers
  include_context 'with the policy store experiment active'
  include_context 'with policy store helpers'

  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:project) { create(:project, :request_access_disabled, group: group) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:organization_owner) do
    create(:organization_user, :owner, organization: project.organization).user.tap do |user|
      project.add_maintainer(user)
    end
  end

  let(:gate_trigger) { ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_CHANGE_REQUESTED }
  let(:path) { 'project.settings.request_access_enabled' }
  let(:current_user) { maintainer }
  let(:engine) { stub_govern_glaz_engine }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path }, <<~FIELDS)
      governSettingsPreview {
        error
        incompletePolicyIds
        undecidedPolicyIds
        settings {
          path state expected actual violated messages overlapped
          policies { id name mode state expected violated message webPath }
        }
      }
    FIELDS
  end

  let(:policy) do
    create_policy(
      organization_id: project.organization_id, name: 'Request access', trigger_type: gate_trigger,
      mode: 'enforce', actions: [{ 'type' => 'block', 'value' => { 'message' => 'Keep request access on.' } }],
      rules: [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'request_access_enabled', 'value' => true } }]
    )
  end

  subject(:request) { post_graphql(query, current_user: current_user) }

  def preview
    graphql_data_at(:project, :govern_settings_preview)
  end

  before do
    stub_feature_flags(security_policies_v2: true)

    # Created before the engine is stubbed, so the store validates its rules with the real engine.
    policy
    engine.dry_run_decisions[gate_trigger] = [{
      policy_id: policy.id, name: policy.name, mode: 'enforce', matched: true, error: nil,
      violation_details: [{ path: path, expected: true }],
      reasons: [{ message: 'violation', details: { 'path' => path } }],
      actions: [{ action_type: 'block', message: 'Keep request access on.', params: {}, gating: true }]
    }]
  end

  it 'previews the settings the policies govern, from one service call' do
    expect(::Govern::PolicyEngine::PreviewService).to receive(:new).once.and_call_original

    request

    expect(preview).to eq(
      'error' => nil,
      'incompletePolicyIds' => [],
      'undecidedPolicyIds' => [],
      'settings' => [{
        'path' => path, 'state' => 'LOCKED', 'expected' => true, 'actual' => false, 'violated' => true,
        'messages' => ['Keep request access on.'], 'overlapped' => false,
        'policies' => [{
          'id' => policy.id, 'name' => 'Request access', 'mode' => 'enforce', 'state' => 'LOCKED',
          'expected' => true, 'violated' => true, 'message' => 'Keep request access on.', 'webPath' => nil
        }]
      }]
    )
  end

  context 'when the user can read the policies of the organization' do
    let(:current_user) { organization_owner }

    it 'links the policy' do
      request

      expect(graphql_dig_at(preview, :settings, :policies, :web_path)).to eq(
        [Gitlab::Routing.url_helpers.security_policy_store_policy_organization_path(project.organization, policy.id)]
      )
    end
  end

  shared_examples 'a hidden preview' do
    it 'returns null without running the preview' do
      expect(::Govern::PolicyEngine::PreviewService).not_to receive(:new)

      request

      expect_graphql_errors_to_be_empty
      expect(preview).to be_nil
    end
  end

  context 'when the user lacks update_project on the project' do
    let(:current_user) { developer }

    it_behaves_like 'a hidden preview'
  end

  context 'when a custom role opens the settings page to a guest without update_project' do
    let_it_be(:guest) { create(:user) }

    let(:current_user) { guest }

    before_all do
      role = create(:member_role, :guest, namespace: group, archive_project: true)
      create(:project_member, :guest, member_role: role, user: guest, project: project)
    end

    before do
      stub_licensed_features(custom_roles: true, security_orchestration_policies: true)
    end

    it 'can view the settings page' do
      expect(Ability.allowed?(guest, :view_edit_page, project)).to be(true)
    end

    it_behaves_like 'a hidden preview'
  end

  context 'when only the organization opted into the policy store experiment' do
    let_it_be(:opted_out_group) { create(:group, organization: project.organization) }
    let_it_be(:opted_out_project) do
      create(:project, :request_access_disabled, group: opted_out_group, organization: project.organization,
        maintainers: [maintainer])
    end

    let(:query) do
      graphql_query_for(:project, { full_path: opted_out_project.full_path }, 'governSettingsPreview { error }')
    end

    before do
      opt_organization_into_policy_store!(project.organization)
    end

    it 'previews the project' do
      request

      expect(preview).to eq('error' => nil)
    end
  end

  context 'when the policy store experiment is not active' do
    before do
      stub_application_setting(policy_store_experiment_enabled: false)
    end

    it 'returns null without asking the engine' do
      expect(engine).not_to receive(:evaluate_dry_run)

      request

      expect(preview).to be_nil
    end
  end

  context 'when the engine fails' do
    before do
      allow(engine).to receive(:evaluate_dry_run).and_raise(RuntimeError, 'store token rejected')
    end

    it 'returns no settings and only the generic error' do
      request

      expect(preview).to eq(
        'error' => 'preview unavailable', 'incompletePolicyIds' => [], 'undecidedPolicyIds' => [], 'settings' => []
      )
    end
  end

  context 'when the service reports policies that can refuse saves no setting shows' do
    let(:result) do
      ::Govern::PolicyEngine::PreviewService::Result.new(
        previews: {
          'project.settings.forking_access_level' => ::Govern::PolicyEngine::PreviewService::Preview.new(
            path: 'project.settings.forking_access_level', state: :warn, expected: 'private', actual: 'enabled',
            violated: false, messages: [], overlapped: true,
            policies: [{ id: 3, name: 'Warn on forks', mode: 'warn', state: :warn, expected: 'private',
                         violated: false, message: nil, web_path: nil }]
          )
        },
        incomplete_policy_ids: [7, 8],
        undecided_policy_ids: [9]
      )
    end

    before do
      allow_next_instance_of(::Govern::PolicyEngine::PreviewService) do |service|
        allow(service).to receive(:execute).and_return(result)
      end
    end

    it 'lists them next to the settings it previews' do
      request

      expect(preview).to include(
        'incompletePolicyIds' => [7, 8],
        'undecidedPolicyIds' => [9],
        'settings' => [a_hash_including('state' => 'WARN', 'expected' => 'private', 'overlapped' => true,
          'policies' => [a_hash_including('id' => 3, 'state' => 'WARN', 'message' => nil)])]
      )
    end
  end

  it 'can be resolved for only one project per request' do
    other_project = create(:project, group: group, maintainers: [maintainer])

    post_graphql(<<~QUERY, current_user: current_user)
      {
        first: project(fullPath: "#{project.full_path}") { governSettingsPreview { error } }
        second: project(fullPath: "#{other_project.full_path}") { governSettingsPreview { error } }
      }
    QUERY

    expect_graphql_errors_to_include(
      '"governSettingsPreview" field can be requested only for 1 Project(s) at a time.'
    )
  end

  describe 'granular token permissions' do
    let(:user) { maintainer }
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_govern_policy]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', [:read_project] do
      let(:parent_data_path) { [:project] }
      let(:field_data_path) { [:project, :govern_settings_preview] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_govern_policy] do
      let(:skipped_data_path) { [:project, :govern_settings_preview, :settings] }
    end
  end
end
