# frozen_string_literal: true

require 'spec_helper'

# FIXME: feature_category is fixed but this test covers integrations that
# are owned by different groups
RSpec.describe API::Integrations, feature_category: :not_owned do # rubocop:disable RSpec/FeatureCategory -- See above
  include Integrations::TestHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:user2) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, namespace: user.namespace) }
  let_it_be(:project2) { create(:project, creator_id: user.id, namespace: user.namespace) }

  let_it_be(:available_integration_names) do
    Integration::EE_PROJECT_LEVEL_ONLY_INTEGRATION_NAMES.union(Integration::GOOGLE_CLOUD_PLATFORM_INTEGRATION_NAMES)
  end

  let_it_be_with_reload(:project_integrations_map) do
    available_integration_names.index_with do |name|
      create(integration_factory(name), :inactive, project: project)
    end
  end

  before do
    stub_saas_features(google_cloud_support: true)
  end

  shared_examples 'handling google artifact registry conditions' do |unavailable_status: :not_found|
    shared_examples 'does not change integrations count' do
      it 'leaves the project integrations count unchanged' do
        expect { subject }.not_to change { project.integrations.count }
      end
    end

    context 'when google artifact registry feature is unavailable' do
      before do
        stub_saas_features(google_cloud_support: false)
      end

      it_behaves_like 'returning response status', unavailable_status
      it_behaves_like 'does not change integrations count'
    end
  end

  shared_examples 'observes allow list settings' do |allowed_status:, blocked_status:|
    def stub_allow_list_license(allowed:)
      licensed_features = { integrations_allow_list: allowed }
      licensed_features[:github_integration] = true if integration == 'github'

      stub_licensed_features(licensed_features)
    end

    context 'when application settings do not allow all integrations' do
      before do
        stub_allow_list_license(allowed: true)
        stub_application_setting(allow_all_integrations: false)
      end

      it "returns #{blocked_status}" do
        request

        expect(response).to have_gitlab_http_status(blocked_status)
      end

      context 'when integration is in allowlist' do
        before do
          stub_application_setting(allowed_integrations: [integration])
        end

        it "returns #{allowed_status}" do
          request

          expect(response).to have_gitlab_http_status(allowed_status)
        end
      end

      context 'when license is insufficient' do
        before do
          stub_allow_list_license(allowed: false)
        end

        it "returns #{allowed_status}" do
          request

          expect(response).to have_gitlab_http_status(allowed_status)
        end
      end
    end
  end

  %w[integrations services].each do |endpoint|
    where(:integration) do
      Integration::EE_PROJECT_LEVEL_ONLY_INTEGRATION_NAMES.union(Integration::GOOGLE_CLOUD_PLATFORM_INTEGRATION_NAMES)
    end

    with_them do
      integration = params[:integration]

      describe "PUT /projects/:id/#{endpoint}/#{integration.dasherize}" do
        it_behaves_like 'set up an integration', endpoint: endpoint, integration: integration,
          parent_resource_name: 'project' do
          let(:parent_resource) { project }
          let(:integrations_map) { project_integrations_map }

          it_behaves_like 'observes allow list settings', allowed_status: :ok, blocked_status: :bad_request
        end
      end

      describe "DELETE /projects/:id/#{endpoint}/#{integration.dasherize}" do
        it_behaves_like 'disable an integration', endpoint: endpoint, integration: integration,
          parent_resource_name: 'project' do
          let(:parent_resource) { project }
          let(:integrations_map) { project_integrations_map }

          it_behaves_like 'observes allow list settings', allowed_status: :no_content, blocked_status: :not_found
        end
      end

      describe "GET /projects/:id/#{endpoint}/#{integration.dasherize}" do
        it_behaves_like 'get an integration settings', endpoint: endpoint, integration: integration,
          parent_resource_name: 'project' do
          let(:parent_resource) { project }
          let(:integrations_map) { project_integrations_map }

          it_behaves_like 'observes allow list settings', allowed_status: :ok, blocked_status: :not_found
        end
      end
    end
  end

  describe 'POST /slack/trigger' do
    before do
      stub_application_setting(slack_app_verification_token: 'token')
    end

    let(:integration) { ::Integrations::GitlabSlackApplication.to_param }

    subject(:request) { post api('/slack/trigger'), params: { token: 'token', text: 'help' } }

    it_behaves_like 'observes allow list settings', allowed_status: :ok, blocked_status: :not_found
  end

  describe 'audit events' do
    let_it_be(:group) { create(:group, owners: user) }
    let_it_be_with_reload(:integration) { create(:asana_integration, :group, group: group) }

    def expect_updated_audit
      expect(::Gitlab::Audit::Auditor).to receive(:audit)
        .with(a_hash_including(name: 'integration_updated', author: user, scope: group))
    end

    it 'audits an update through PUT /groups/:id/integrations/:slug' do
      expect_updated_audit

      put api("/groups/#{group.id}/integrations/asana", user), params: { api_key: 'new-key' }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'audits disabling through DELETE /groups/:id/integrations/:slug as an update' do
      expect_updated_audit

      delete api("/groups/#{group.id}/integrations/asana", user)

      expect(response).to have_gitlab_http_status(:no_content)
      expect(integration.reload).not_to be_active
    end
  end

  describe 'POST /projects/:id/integrations/mattermost_slash_commands/trigger' do
    before_all do
      create(:mattermost_slash_commands_integration, project: project)
    end

    let(:integration) { ::Integrations::MattermostSlashCommands.to_param }

    let(:params) { { token: 'secrettoken', text: 'help' } }

    subject(:request) { post api("/projects/#{project.id}/integrations/#{integration}/trigger"), params: params }

    it_behaves_like 'observes allow list settings', allowed_status: :ok, blocked_status: :not_found
  end

  describe 'Google Artifact Registry' do
    shared_examples 'handling google artifact registry conditions' do |unavailable_status: :not_found|
      shared_examples 'does not change integrations count' do
        it 'leaves the project integrations count unchanged' do
          expect { subject }.not_to change { project.integrations.count }
        end
      end

      context 'when google artifact registry feature is unavailable' do
        before do
          stub_saas_features(google_cloud_support: false)
        end

        it_behaves_like 'returning response status', unavailable_status
        it_behaves_like 'does not change integrations count'
      end
    end

    describe 'PUT /projects/:id/integrations/google-cloud-platform-artifact-registry' do
      let(:params) do
        {
          workload_identity_pool_project_number: '917659427920',
          workload_identity_pool_id: 'gitlab-gcp-demo',
          workload_identity_pool_provider_id: 'gitlab-gcp-prod-gitlab-org',
          artifact_registry_project_id: 'dev-gcp-9abafed1',
          artifact_registry_location: 'us-east1',
          artifact_registry_repositories: 'demo'
        }
      end

      let(:url) { api("/projects/#{project.id}/integrations/google-cloud-platform-artifact-registry", user) }

      it_behaves_like 'handling google artifact registry conditions', unavailable_status: :bad_request do
        subject { put url, params: params }
      end
    end

    describe 'DELETE /projects/:id/integrations/google-cloud-platform-artifact-registry' do
      let(:url) { api("/projects/#{project.id}/integrations/google-cloud-platform-artifact-registry", user) }

      before do
        project_integrations_map['google_cloud_platform_artifact_registry'].activate!
      end

      it_behaves_like 'handling google artifact registry conditions' do
        subject { delete url }
      end
    end

    describe 'GET /projects/:id/integrations/google-cloud-platform-artifact-registry' do
      let(:url) { api("/projects/#{project.id}/integrations/google-cloud-platform-artifact-registry", user) }

      before do
        project_integrations_map['google_cloud_platform_artifact_registry'].activate!
      end

      it_behaves_like 'handling google artifact registry conditions' do
        subject { get url }
      end
    end
  end

  context 'when Google Cloud Workload Identity Federation integration feature is unavailable' do
    let(:url) { api("/projects/#{project.id}/integrations/google-cloud-platform-workload-identity-federation", user) }

    before do
      project_integrations_map['google_cloud_platform_workload_identity_federation'].activate!
      stub_saas_features(google_cloud_support: false)
    end

    describe 'GET /projects/:id/integrations/google-cloud-workload-identity-federation' do
      it_behaves_like 'returning response status', :not_found do
        subject { get url }
      end
    end

    describe 'PUT /projects/:id/integrations/google-cloud-workload-identity-federation' do
      let(:params) do
        {
          workload_identity_federation_project_id: 'google-wlif-project-id',
          workload_identity_federation_project_number: '123456789',
          workload_identity_pool_id: 'wlif-pool-id',
          workload_identity_pool_provider_id: 'wlif-pool-provider-id'
        }
      end

      it_behaves_like 'returning response status', :bad_request do
        subject { put url, params: params }
      end
    end

    describe 'DELETE /projects/:id/integrations/google-cloud-workload-identity-federation' do
      it_behaves_like 'returning response status', :not_found do
        subject { delete url }
      end
    end
  end

  describe 'Workday', :saas_workday_group_integration do
    let_it_be(:group) { create(:group, owners: [user]) }
    let_it_be(:subgroup) { create(:group, parent: group) }

    let(:params) do
      {
        people_report_url: 'https://workday.example.com/people',
        workforce_units_report_url: 'https://workday.example.com/units',
        token_url: 'https://workday.example.com/token',
        client_id: 'client-id',
        client_secret: 'client-secret',
        refresh_token: 'refresh-token'
      }
    end

    before do
      stub_licensed_features(workforce_hierarchies: true)
    end

    describe 'PUT /groups/:id/integrations/workday' do
      it 'creates the integration on a top-level group', :aggregate_failures do
        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(a_hash_including(name: 'integration_created', author: user, scope: group))

        put api("/groups/#{group.id}/integrations/workday", user), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['properties'].keys).not_to include('client_secret', 'refresh_token')
        expect(group.integrations.sole).to be_a(Integrations::Workday)
      end

      it 'is not available on a subgroup' do
        put api("/groups/#{subgroup.id}/integrations/workday", user), params: params

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(Integrations::Workday.count).to eq(0)
      end

      it 'is not available on a project' do
        put api("/projects/#{project.id}/integrations/workday", user), params: params

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(Integrations::Workday.count).to eq(0)
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(workday_integration: false)
        end

        it 'is not available' do
          put api("/groups/#{group.id}/integrations/workday", user), params: params

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      context 'when the licensed feature is not available' do
        before do
          stub_licensed_features(workforce_hierarchies: false)
        end

        it 'is not available' do
          put api("/groups/#{group.id}/integrations/workday", user), params: params

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end
    end

    describe 'DELETE /groups/:id/integrations/workday' do
      let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

      it 'disables the integration and records an audit event', :aggregate_failures do
        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(a_hash_including(name: 'integration_updated', author: user, scope: group))

        delete api("/groups/#{group.id}/integrations/workday", user)

        expect(response).to have_gitlab_http_status(:no_content)
        expect(integration.reload).to have_attributes(active: false, client_secret: nil, refresh_token: nil)
      end

      it 'keeps the workforce hierarchy', :aggregate_failures do
        hierarchy = create(:workforce_hierarchy, group: group, integration: integration)
        membership = create(:workforce_unit_membership, unit: create(:workforce_unit, hierarchy: hierarchy))
        defect = create(:workforce_sync_defect, hierarchy: hierarchy)

        delete api("/groups/#{group.id}/integrations/workday", user)

        expect(response).to have_gitlab_http_status(:no_content)
        expect(Workforce::Hierarchy.where(id: hierarchy.id)).to exist
        expect(Workforce::Person.where(id: membership.workforce_person_id)).to exist
        expect(Workforce::Unit.where(id: membership.workforce_unit_id)).to exist
        expect(Workforce::UnitMembership.where(id: membership.id)).to exist
        expect(Workforce::SyncDefect.where(id: defect.id)).to exist
      end
    end

    describe 'GET /groups/:id/integrations/workday' do
      before_all do
        create(:workday_integration, group: group)
      end

      it 'returns the settings without the secrets', :aggregate_failures do
        get api("/groups/#{group.id}/integrations/workday", user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).not_to include('workday-client-secret', 'workday-refresh-token')
      end

      it 'is not found on a subgroup' do
        get api("/groups/#{subgroup.id}/integrations/workday", user)

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'is listed with the active integrations' do
        get api("/groups/#{group.id}/integrations", user)

        expect(json_response.pluck('slug')).to include('workday')
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(workday_integration: false)
        end

        it 'is not found and not listed', :aggregate_failures do
          get api("/groups/#{group.id}/integrations/workday", user)

          expect(response).to have_gitlab_http_status(:not_found)

          get api("/groups/#{group.id}/integrations", user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.pluck('slug')).not_to include('workday')
        end
      end
    end
  end
end
