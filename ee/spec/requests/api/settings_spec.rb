# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Settings, 'EE Settings', :aggregate_failures, feature_category: :shared do
  using RSpec::Parameterized::TableSyntax
  include StubENV

  let(:user) { create(:user) }
  let(:path) { "/application/settings" }

  let_it_be(:admin) { create(:admin) }
  let_it_be(:project) { create(:project) }

  let_it_be(:default_organization) { create(:organization) }

  before do
    stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
    allow(::Organizations::Organization).to receive(:default_organization).and_return(default_organization)
  end

  it_behaves_like 'GET request permissions for admin mode'

  describe 'GET /application/settings' do
    it "returns application settings" do
      get api(path, admin, admin_mode: true)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to be_an Hash
      expect(json_response['receptive_cluster_agents_enabled']).to be(false)
    end
  end

  describe "PUT /application/settings" do
    it_behaves_like 'PUT request permissions for admin mode' do
      let(:params) { { file_template_project_id: project.id } }
    end

    it 'sets EE specific settings' do
      stub_licensed_features(
        custom_file_templates: true,
        cluster_receptive_agents: true
      )

      put api(path, admin, admin_mode: true),
        params: {
          file_template_project_id: project.id,
          package_metadata_purl_types: [1],
          receptive_cluster_agents_enabled: true
        }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['file_template_project_id']).to eq(project.id)
      expect(json_response['package_metadata_purl_types']).to eq([1])
      expect(json_response['receptive_cluster_agents_enabled']).to be(true)
    end

    context 'service access tokens expiration enforced setting' do
      let(:params) { { file_template_project_id: project.id, service_access_tokens_expiration_enforced: false } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['service_access_tokens_expiration_enforced']).to be(false)
      end
    end

    context 'allow top_level group owners to create service accounts' do
      let(:params) { { file_template_project_id: project.id, allow_top_level_group_owners_to_create_service_accounts: true } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['allow_top_level_group_owners_to_create_service_accounts']).to be(true)
      end
    end

    context 'use_nats_for_audit_streaming setting' do
      let(:params) { { use_nats_for_audit_streaming: true } }

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets the setting' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['use_nats_for_audit_streaming']).to be(true)
        expect(ApplicationSetting.current.use_nats_for_audit_streaming).to be(true)
      end
    end

    context 'allow enforce_pipl_compliance in application settings' do
      let(:params) { { enforce_pipl_compliance: true } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting when licensed feature is available' do
        stub_saas_features(pipl_compliance: true)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['enforce_pipl_compliance']).to be(true)
      end

      it 'does not set the value when licensed feature is not available' do
        params[:enforce_pipl_compliance] = false
        stub_saas_features(pipl_compliance: false)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['enforce_pipl_compliance']).to be(false)
      end
    end

    context 'with duo_features_enabled settings' do
      let(:params) { { duo_features_enabled: false, lock_duo_features_enabled: true } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting when licensed feature is there' do
        stub_licensed_features(ai_features: true)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_features_enabled']).to be(false)
        expect(json_response['lock_duo_features_enabled']).to be(true)
      end

      it 'does not set the value when licensed feature is not there' do
        stub_licensed_features(ai_features: false)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_features_enabled']).to be(true)
        expect(json_response['lock_duo_features_enabled']).to be(false)
      end
    end

    context 'with duo_code_suggestions_enabled settings' do
      let(:params) { { duo_code_suggestions_enabled: false, lock_duo_code_suggestions_enabled: true } }

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting when licensed feature is there' do
        stub_licensed_features(ai_features: true)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_code_suggestions_enabled']).to be(false)
        expect(json_response['lock_duo_code_suggestions_enabled']).to be(true)
      end

      context 'when the setting is turned off without the lock' do
        let(:params) { { duo_code_suggestions_enabled: false, lock_duo_code_suggestions_enabled: false } }

        it 'locks the setting' do
          stub_licensed_features(ai_features: true)

          api_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['duo_code_suggestions_enabled']).to be(false)
          expect(json_response['lock_duo_code_suggestions_enabled']).to be(true)
        end
      end

      context 'when the setting is turned on again without the lock' do
        let(:params) { { duo_code_suggestions_enabled: true } }

        before do
          stub_licensed_features(ai_features: true)

          put api(path, admin, admin_mode: true), params: { duo_code_suggestions_enabled: false }
        end

        it 'clears the lock' do
          api_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['duo_code_suggestions_enabled']).to be(true)
          expect(json_response['lock_duo_code_suggestions_enabled']).to be(false)
        end
      end

      it 'does not set the value when licensed feature is not there' do
        stub_licensed_features(ai_features: false)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(ApplicationSetting.current.reload.duo_code_suggestions_enabled).to be(true)
        expect(ApplicationSetting.current.lock_duo_code_suggestions_enabled).to be(false)
      end

      it 'ignores the attributes on GitLab.com' do
        stub_licensed_features(ai_features: true)
        stub_saas_features(gitlab_duo_saas_only: true)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(ApplicationSetting.current.reload.duo_code_suggestions_enabled).to be(true)
        expect(ApplicationSetting.current.lock_duo_code_suggestions_enabled).to be(false)
      end
    end

    context 'cascade duo settings on update' do
      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      before do
        stub_licensed_features(ai_features: true)
      end

      context 'when duo_features_enabled and lock_duo_features_enabled both change' do
        let(:params) { { duo_features_enabled: false, lock_duo_features_enabled: true } }

        it 'enqueues AppConfig::CascadeDuoSettingsWorker with the changed settings' do
          expect(AppConfig::CascadeDuoSettingsWorker)
            .to receive(:perform_async)
            .with(hash_including('duo_features_enabled' => false, 'lock_duo_features_enabled' => true))

          api_request
        end
      end

      context 'when only lock_duo_features_enabled changes' do
        let(:params) { { lock_duo_features_enabled: true } }

        it 'enqueues AppConfig::CascadeDuoSettingsWorker with lock_duo_features_enabled' do
          expect(AppConfig::CascadeDuoSettingsWorker)
            .to receive(:perform_async)
            .with(hash_including('lock_duo_features_enabled' => true))

          api_request
        end
      end
    end

    context 'GitLab.com restrictions for duo settings' do
      let(:params) { { duo_features_enabled: false, duo_remote_flows_enabled: false, duo_workflows_default_image_registry: 'registry.example.com' } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      context 'when on GitLab.com', :saas do
        before do
          stub_licensed_features(ai_features: true)
        end

        it 'prevents updating duo_features_enabled, duo_remote_flows_enabled, and duo_workflows_default_image_registry' do
          # Set initial values using update_columns to bypass SaaS validation
          ApplicationSetting.find_or_create_without_cache.update_columns(
            duo_features_enabled: true,
            duo_remote_flows_enabled: true,
            duo_workflows_default_image_registry: 'registry.gitlab.com'
          )

          api_request

          expect(response).to have_gitlab_http_status(:ok)
          # Values should remain unchanged
          expect(json_response['duo_features_enabled']).to be(true)
          expect(json_response['duo_remote_flows_enabled']).to be(true)
          expect(json_response['duo_workflows_default_image_registry']).to eq('registry.gitlab.com')
        end

        it 'still allows reading the settings' do
          ApplicationSetting.find_or_create_without_cache.update_columns(
            duo_features_enabled: false,
            duo_remote_flows_enabled: false,
            duo_workflows_default_image_registry: 'registry.gitlab.com'
          )

          get api(path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['duo_features_enabled']).to be(false)
          expect(json_response['duo_remote_flows_enabled']).to be(false)
          expect(json_response['duo_workflows_default_image_registry']).to eq('registry.gitlab.com')
        end
      end

      context 'when not on GitLab.com' do
        before do
          stub_licensed_features(ai_features: true)
        end

        it 'allows updating duo_features_enabled, duo_remote_flows_enabled, and duo_workflows_default_image_registry' do
          # Set initial values
          ApplicationSetting.find_or_create_without_cache.update_columns(
            duo_features_enabled: true,
            duo_remote_flows_enabled: true,
            duo_workflows_default_image_registry: nil
          )

          api_request

          expect(response).to have_gitlab_http_status(:ok)
          # Values should be updated
          expect(json_response['duo_features_enabled']).to be(false)
          expect(json_response['duo_remote_flows_enabled']).to be(false)
          expect(json_response['duo_workflows_default_image_registry']).to eq('registry.example.com')
        end
      end
    end

    context 'with duo_scheduled_automations settings' do
      # The public attributes are duo_scheduled_automations_*; the columns are still
      # duo_scheduled_triggers_*, so assert both sides of the translation.
      let(:params) do
        { duo_scheduled_automations_enabled: false, lock_duo_scheduled_automations_enabled: true }
      end

      let(:current_settings) { ApplicationSetting.find_or_create_without_cache }

      before do
        stub_licensed_features(ai_features: true)
      end

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it_behaves_like 'PUT request permissions for admin mode'

      it 'writes both params through to the duo_scheduled_triggers columns' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(current_settings.reload.duo_scheduled_triggers_enabled).to be(false)
        expect(current_settings.lock_duo_scheduled_triggers_enabled).to be(true)
      end

      it 'exposes the column under the automations name and not the triggers name' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_scheduled_automations_enabled']).to be(false)
        expect(json_response).not_to have_key('duo_scheduled_triggers_enabled')
      end

      it 'ignores the pre-rename param name' do
        current_settings.update_columns(duo_scheduled_triggers_enabled: false)

        expect do
          put api(path, admin, admin_mode: true),
            params: { duo_scheduled_triggers_enabled: true, signup_enabled: true }
        end.not_to change { current_settings.reload.duo_scheduled_triggers_enabled }.from(false)

        expect(response).to have_gitlab_http_status(:ok)
      end

      describe 'duo_scheduled_automations_availability' do
        where(:availability, :expected_enabled, :expected_lock) do
          true  | true  | false
          false | false | true
        end

        with_them do
          it 'maps onto both duo_scheduled_triggers columns and echoes the new key' do
            current_settings.update_columns(
              duo_scheduled_triggers_enabled: !availability,
              lock_duo_scheduled_triggers_enabled: availability
            )

            put api(path, admin, admin_mode: true),
              params: { duo_scheduled_automations_availability: availability }.to_json,
              headers: { 'CONTENT_TYPE' => 'application/json' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response['duo_scheduled_automations_availability']).to be(expected_enabled)
            expect(current_settings.reload.duo_scheduled_triggers_enabled).to be(expected_enabled)
            expect(current_settings.lock_duo_scheduled_triggers_enabled).to be(expected_lock)
          end
        end
      end

      context 'when on GitLab.com', :saas do
        it 'rejects the update' do
          api_request

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']['base']).to include('Duo settings cannot be modified on GitLab.com')
          expect(current_settings.reload.duo_scheduled_triggers_enabled).to be(true)
        end
      end
    end

    context 'with disabled_direct_code_suggestions settings', :with_cloud_connector do
      let(:params) { { disabled_direct_code_suggestions: true } }

      it_behaves_like 'PUT request permissions for admin mode'

      subject(:api_request) do
        put api(path, admin, admin_mode: true), params: params
      end

      it 'sets setting when code suggestions are available' do
        allow(GitlabSubscriptions::AddOnPurchase)
          .to receive(:exists_for_unit_primitive?)
          .with(:complete_code, :instance)
          .and_return(true)

        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['disabled_direct_code_suggestions']).to be(true)
      end

      it 'does not set the value when code suggestions are not available' do
        api_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['disabled_direct_code_suggestions']).to be_nil
      end
    end

    context 'elasticsearch settings' do
      it 'limits namespaces and projects properly' do
        namespace_ids = create_list(:namespace, 2).map(&:id)
        project_ids = create_list(:project, 2).map(&:id)

        put api('/application/settings', admin, admin_mode: true),
          params: {
            elasticsearch_limit_indexing: true,
            elasticsearch_project_ids: project_ids.join(','),
            elasticsearch_namespace_ids: namespace_ids.join(',')
          }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['elasticsearch_limit_indexing']).to be(true)
        expect(json_response['elasticsearch_project_ids']).to eq(project_ids)
        expect(json_response['elasticsearch_namespace_ids']).to eq(namespace_ids)
        expect(ElasticsearchIndexedNamespace.count).to eq(2)
        expect(ElasticsearchIndexedProject.count).to eq(2)
      end

      it 'removes namespaces and projects properly' do
        stub_ee_application_setting(elasticsearch_limit_indexing: true)
        create(:elasticsearch_indexed_namespace).namespace.id
        create(:elasticsearch_indexed_project).project.id

        put api('/application/settings', admin, admin_mode: true),
          params: {
            elasticsearch_namespace_ids: []
          }.to_json,
          headers: {
            'CONTENT_TYPE' => 'application/json'
          }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['elasticsearch_namespace_ids']).to eq([])
        expect(ElasticsearchIndexedNamespace.count).to eq(0)
        expect(ElasticsearchIndexedProject.count).to eq(1)
      end

      context 'with elasticsearch_index_settings' do
        let_it_be(:_index_setting) do
          create(:elastic_index_setting, alias_name: 'api-test-index', number_of_shards: 5, number_of_replicas: 1)
        end

        subject(:get_application_setting_response) { get api('/application/settings', admin, admin_mode: true) }

        before do
          stub_licensed_features(elastic_search: true)
        end

        it 'returns elasticsearch_index_settings in response' do
          get_application_setting_response

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['elasticsearch_index_settings']).to include(
            'alias_name' => 'api-test-index',
            'number_of_shards' => 5,
            'number_of_replicas' => 1
          )
        end

        context 'when license feature :elastic_search is not available' do
          before do
            stub_licensed_features(elastic_search: false)
          end

          it 'does not return elasticsearch_index_settings in response' do
            get_application_setting_response

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).not_to have_key('elasticsearch_index_settings')
          end
        end
      end
    end

    context 'secret_detection_token_revocation_enabled is true' do
      context 'secret_detection_token_revocation_url value is present' do
        let(:revocation_url) { 'https://example.com/secret_detection_token_revocation' }
        let(:revocation_token_types_url) { 'https://example.com/secret_detection_revocation_token_types' }
        let(:revocation_token) { 'AKDD345$%^^' }

        it 'updates secret_detection_token_revocation_url' do
          put api('/application/settings', admin, admin_mode: true),
            params: {
              secret_detection_token_revocation_enabled: true,
              secret_detection_token_revocation_url: revocation_url,
              secret_detection_token_revocation_token: revocation_token,
              secret_detection_revocation_token_types_url: revocation_token_types_url
            }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['secret_detection_token_revocation_enabled']).to be(true)
          expect(json_response['secret_detection_token_revocation_url']).to eq(revocation_url)
          expect(json_response['secret_detection_revocation_token_types_url']).to eq(revocation_token_types_url)
          expect(json_response['secret_detection_token_revocation_token']).to eq(revocation_token)
        end
      end

      context 'without the token revocation URLs' do
        it 'enables the setting without requiring the URLs' do
          put api('/application/settings', admin, admin_mode: true), params: { secret_detection_token_revocation_enabled: true }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['secret_detection_token_revocation_enabled']).to be(true)
        end
      end
    end

    context 'with billable member management' do
      context 'when the feature is not available' do
        it 'does not change enable_member_promotion_management to true' do
          put api('/application/settings', admin, admin_mode: true),
            params: { enable_member_promotion_management: true }

          expect(json_response['enable_member_promotion_management']).to be(false)
        end
      end

      context 'when the feature is available' do
        before do
          allow_next_instance_of(::ApplicationSettings::UpdateService) do |instance|
            allow(instance).to receive(:member_promotion_management_feature_available?).and_return(true)
          end
        end

        where(param_value: [true, false])

        with_them do
          it 'changes enable_member_promotion_management' do
            ::Gitlab::CurrentSettings.update!(enable_member_promotion_management: !param_value)

            put api('/application/settings', admin, admin_mode: true),
              params: { enable_member_promotion_management: param_value }

            expect(json_response['enable_member_promotion_management']).to eq(param_value)
          end
        end

        context 'when there are pending promotions' do
          before do
            allow_next_instance_of(
              ::GitlabSubscriptions::MemberManagement::SelfManaged::MaxAccessLevelMemberApprovalsFinder
            ) do |instance|
              allow(instance).to receive(:execute).and_return(['mock_non_empty_return'])
            end
          end

          it 'does not change enable_member_promotion_management to false' do
            ::Gitlab::CurrentSettings.update!(enable_member_promotion_management: true)

            put api('/application/settings', admin, admin_mode: true),
              params: { enable_member_promotion_management: false }

            expect(json_response['enable_member_promotion_management']).to be(true)
          end
        end
      end
    end
  end

  shared_examples 'settings for licensed features' do
    let(:attribute_names) { settings.keys.map(&:to_s) }

    before do
      # Make sure the settings exist before the specs
      get api(path, admin, admin_mode: true)
    end

    context 'when the feature is not available' do
      before do
        stub_licensed_features(feature => false)
      end

      it 'hides the attributes in the API' do
        get api(path, admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)
        attribute_names.each do |attribute|
          expect(json_response.keys).not_to include(attribute)
        end
      end

      it 'does not update application settings' do
        put api(path, admin, admin_mode: true), params: settings

        expect(response).to have_gitlab_http_status(:ok)

        expect { put api(path, admin, admin_mode: true), params: settings }
          .not_to change { ApplicationSetting.current.reload.attributes.slice(*attribute_names) }
      end
    end

    context 'when the feature is available' do
      before do
        stub_licensed_features(feature => true)
      end

      it 'includes the attributes in the API' do
        get api(path, admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)
        attribute_names.each do |attribute|
          expect(json_response.keys).to include(attribute)
        end
      end

      it 'allows updating the settings' do
        put api(path, admin, admin_mode: true), params: settings
        expect(response).to have_gitlab_http_status(:ok)

        settings.each do |attribute, value|
          expect(ApplicationSetting.current.public_send(attribute)).to eq(value)
        end
      end
    end
  end

  context 'mirroring settings' do
    let(:settings) { { mirror_max_capacity: 15 } }
    let(:feature) { :repository_mirrors }

    it_behaves_like 'settings for licensed features'
  end

  context 'secret_push_protection_enabled' do
    let(:settings) { { secret_push_protection_available: true } }
    let(:feature) { :secret_push_protection }

    it_behaves_like 'settings for licensed features'
  end

  context 'dependency scanning sbom scan api endpoint limit' do
    let(:settings) do
      {
        dependency_scanning_sbom_scan_api_download_limit: 500,
        dependency_scanning_sbom_scan_api_upload_limit: 500
      }
    end

    let(:feature) { :dependency_scanning }

    it_behaves_like 'settings for licensed features'
  end

  context 'custom email footer' do
    let(:settings) { { email_additional_text: 'this is a scary legal footer' } }
    let(:feature) { :email_additional_text }

    it_behaves_like 'settings for licensed features'
  end

  context 'git_two_factor_session_expiry setting' do
    before do
      stub_feature_flags(two_factor_for_cli: true)
    end

    let(:settings) { { git_two_factor_session_expiry: 10 } }
    let(:feature) { :git_two_factor_enforcement }

    it_behaves_like 'settings for licensed features'
  end

  context 'default project deletion protection' do
    let(:settings) { { default_project_deletion_protection: true } }
    let(:feature) { :default_project_deletion_protection }

    it_behaves_like 'settings for licensed features'
  end

  context 'group_owners_can_manage_default_branch_protection setting' do
    let(:settings) { { group_owners_can_manage_default_branch_protection: false } }
    let(:feature) { :default_branch_protection_restriction_in_groups }

    it_behaves_like 'settings for licensed features'
  end

  context 'custom file template project' do
    let(:settings) { { file_template_project_id: project.id } }
    let(:feature) { :custom_file_templates }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating name disabled for users' do
    let(:settings) { { updating_name_disabled_for_users: true } }
    let(:feature) { :disable_name_update_for_users }

    it_behaves_like 'settings for licensed features'
  end

  context 'merge request approvers rules' do
    let(:settings) do
      {
        disable_overriding_approvers_per_merge_request: true,
        prevent_merge_requests_author_approval: true,
        prevent_merge_requests_committers_approval: true
      }
    end

    let(:feature) { :admin_merge_request_approvers_rules }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating npm packages request forwarding' do
    let(:settings) { { npm_package_requests_forwarding: true } }
    let(:feature) { :package_forwarding }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating rubygems packages request forwarding' do
    let(:settings) { { rubygems_package_requests_forwarding: true } }
    let(:feature) { :package_forwarding }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating virtual registries endpoints api limit' do
    let(:settings) { { virtual_registries_endpoints_api_limit: 500 } }
    let(:feature) { :packages_virtual_registry }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating audit events api limit' do
    let(:settings) { { audit_events_api_limit: 100 } }
    let(:feature) { :admin_audit_log }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating project audit events api limit' do
    let(:settings) { { project_audit_events_api_limit: 100 } }
    let(:feature) { :audit_events }

    it_behaves_like 'settings for licensed features'
  end

  context 'updating group audit events api limit' do
    let(:settings) { { group_audit_events_api_limit: 100 } }
    let(:feature) { :audit_events }

    it_behaves_like 'settings for licensed features'
  end

  context 'maintenance mode' do
    let(:settings) do
      {
        maintenance_mode: true,
        maintenance_mode_message: 'GitLab is in maintenance'
      }
    end

    let(:feature) { :geo }

    it_behaves_like 'settings for licensed features'

    context 'when geo feature is disabled' do
      let(:attribute_names) { settings.keys.map(&:to_s) }

      context "with registration features disabled" do
        before do
          stub_application_setting(usage_ping_features_enabled: false)
        end

        it 'hides the attributes in the API' do
          get api(path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          attribute_names.each do |attribute|
            expect(json_response.keys).not_to include(attribute)
          end
        end

        it 'does not update application settings' do
          put api(path, admin, admin_mode: true), params: settings

          expect(response).to have_gitlab_http_status(:ok)

          expect { put api(path, admin, admin_mode: true), params: settings }
            .not_to change { ApplicationSetting.current.reload.attributes.slice(*attribute_names) }
        end
      end

      context "with registration features enabled" do
        before do
          stub_application_setting(usage_ping_features_enabled: true)
        end

        it 'includes the attributes in the API' do
          get api(path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          attribute_names.each do |attribute|
            expect(json_response.keys).to include(attribute)
          end
        end

        it 'allows updating the settings' do
          put api(path, admin, admin_mode: true), params: settings
          expect(response).to have_gitlab_http_status(:ok)

          settings.each do |attribute, value|
            expect(ApplicationSetting.current.public_send(attribute)).to eq(value)
          end
        end
      end
    end
  end

  context 'password complexity settings' do
    let(:settings) do
      {
        password_number_required: true,
        password_symbol_required: true,
        password_uppercase_required: true,
        password_lowercase_required: true
      }
    end

    let(:feature) { :password_complexity }

    it_behaves_like 'settings for licensed features'
  end

  context 'git abuse rate limit settings', feature_category: :insider_threat do
    let(:user) { create(:user) }

    let(:settings) do
      {
        max_number_of_repository_downloads: 5,
        max_number_of_repository_downloads_within_time_period: 60,
        git_rate_limit_users_allowlist: [user.username],
        git_rate_limit_users_alertlist: [user.id],
        auto_ban_user_on_excessive_projects_download: true
      }
    end

    let(:feature) { :git_abuse_rate_limit }

    it_behaves_like 'settings for licensed features'
  end

  context 'disable personal access tokens setting' do
    let(:settings) { { disable_personal_access_tokens: false } }
    let(:feature) { :disable_personal_access_tokens }

    it_behaves_like 'settings for licensed features'
  end

  context 'delete unconfirmed users setting' do
    let(:feature) { :delete_unconfirmed_users }
    let(:settings) do
      {
        delete_unconfirmed_users: true,
        unconfirmed_users_delete_after_days: 30
      }
    end

    before do
      # email confirmation cannot be `off` if `delete_unconfirmed_users` is true
      stub_application_setting_enum('email_confirmation_setting', 'soft')
    end

    it_behaves_like 'settings for licensed features'
  end

  describe 'Duo Code Review level settings' do
    let(:params) { { duo_code_review_level_allowed: true, duo_code_review_default_level: 'standard' } }

    before do
      allow(::Gitlab::Duo::CodeReview).to receive(:level_settings_available?).and_return(available)
    end

    context 'when the settings are available' do
      let(:available) { true }

      it 'updates and exposes the settings', :aggregate_failures do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to include(
          'duo_code_review_level_allowed' => true,
          'duo_code_review_default_level' => 'standard'
        )
        expect(json_response).not_to include('lock_duo_code_review_default_depth')
      end

      it 'rejects an unknown level' do
        put api('/application/settings', admin, admin_mode: true), params: { duo_code_review_default_level: 'extreme' }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when the settings are not available' do
      let(:available) { false }

      it 'ignores and hides the settings', :aggregate_failures do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).not_to include('duo_code_review_default_level')
        expect(ApplicationSetting.current.duo_code_review_default_depth).to eq('lite')
      end
    end
  end

  describe 'auto_duo_code_review_enabled' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:duo_enterprise_add_on) { create(:gitlab_subscription_add_on, :duo_enterprise) }
    let_it_be(:duo_core_add_on) { create(:gitlab_subscription_add_on, :duo_core) }
    let_it_be(:duo_pro_add_on) { create(:gitlab_subscription_add_on, :duo_pro) }
    let(:application_setting) { create(:application_setting) }

    context 'with duo_enterprise add-on' do
      let(:params) { { auto_duo_code_review_enabled: true } }

      before do
        stub_ee_application_setting(duo_features_enabled: true)
        create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: duo_enterprise_add_on)
      end

      it 'allows setting auto_duo_code_review_enabled' do
        put api('/application/settings', admin, admin_mode: true), params: params
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['auto_duo_code_review_enabled']).to be(true)
      end

      it 'allows disabling auto_duo_code_review_enabled' do
        put api('/application/settings', admin, admin_mode: true), params: { auto_duo_code_review_enabled: false }
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['auto_duo_code_review_enabled']).to be(false)
      end
    end

    context 'with duo_core or duo_pro add-ons' do
      let(:params) { { auto_duo_code_review_enabled: true } }

      where(:add_on_type, :add_on) do
        [
          ['duo_core', ref(:duo_core_add_on)],
          ['duo_pro',  ref(:duo_pro_add_on)]
        ]
      end

      with_them do
        before do
          stub_ee_application_setting(duo_features_enabled: true)
          create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: add_on)
        end

        it "does not allow setting auto_duo_code_review_enabled with #{params[:add_on_type]} (not supported at application level yet)" do
          put api('/application/settings', admin, admin_mode: true), params: params
          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['auto_duo_code_review_enabled']).to be_nil
        end
      end
    end

    context 'with duo_foundational_flows_enabled set' do
      let(:params) { { auto_duo_code_review_enabled: true } }

      where(:add_on_type, :add_on) do
        [
          ['duo_core', ref(:duo_core_add_on)],
          ['duo_pro',  ref(:duo_pro_add_on)]
        ]
      end

      with_them do
        before do
          stub_ee_application_setting(duo_features_enabled: true)
          ApplicationSetting.current.update!(duo_foundational_flows_enabled: true)
          create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: add_on)
        end

        it "does not enable #{params[:add_on_type]} support (setting not exposed in UI yet)" do
          put api('/application/settings', admin, admin_mode: true), params: params
          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['auto_duo_code_review_enabled']).to be_nil
        end
      end
    end

    context 'without proper configuration' do
      where(:duo_features_enabled, :has_duo_enterprise, :param, :value, :result) do
        false | false | 'auto_duo_code_review_enabled' | false | nil
        false | true  | 'auto_duo_code_review_enabled' | false | nil
        true  | false | 'auto_duo_code_review_enabled' | false | nil
        true  | false | 'auto_duo_code_review_enabled' | true  | nil
        true  | true  | 'auto_duo_code_review_enabled' | false | false
        true  | true  | 'auto_duo_code_review_enabled' | true  | true
      end

      with_them do
        let(:params) { { param => value } }

        before do
          application_setting.update!(duo_features_enabled: duo_features_enabled)

          if has_duo_enterprise
            create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: duo_enterprise_add_on)
          end
        end

        it 'handles the setting correctly based on configuration' do
          put api('/application/settings', admin, admin_mode: true), params: params

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response[param]).to eq(result)
        end
      end
    end
  end

  describe 'Duo code review decision settings' do
    let(:params) { { duo_code_review_decisions_enabled: true } }

    before do
      stub_ee_application_setting(duo_features_enabled: true, duo_foundational_flows_enabled: true)
    end

    context 'when Duo code review decisions are available' do
      before do
        stub_ee_application_setting(instance_level_ai_beta_features_enabled: true)
        create(:gitlab_subscription_add_on_purchase, :self_managed, :duo_enterprise)
      end

      it 'persists the settings' do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_code_review_decisions_enabled']).to be(true)
      end
    end

    context 'when Duo code review decisions are not available' do
      it 'ignores the settings' do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_code_review_decisions_enabled']).to be_nil
      end
    end
  end

  context 'foundational_agents_statuses' do
    include_context 'with mocked Foundational Chat Agents'

    let(:foundational_agents_statuses) { nil }
    let(:params) { { foundational_agents_statuses: foundational_agents_statuses } }

    subject(:update_settings) do
      put api('/application/settings', admin, admin_mode: true), params: params
    end

    before do
      default_organization.foundational_agents_statuses = []

      update_settings
    end

    context 'when is nil' do
      let(:foundational_agents_statuses) { nil }

      it 'is optional' do
        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    context 'when valid' do
      let(:foundational_agents_statuses) do
        [
          { 'reference' => foundational_chat_agent_1_ref, 'enabled' => false },
          { 'reference' => foundational_chat_agent_2_ref, 'enabled' => true }
        ]
      end

      it 'updates namespace ai settings' do
        expect(response).to have_gitlab_http_status(:ok)
        expect(default_organization.reload.foundational_agents_statuses).to match_array([
          { description: "First agent", enabled: false, name: "Agent 1", reference: "agent_1" },
          { description: "Second agent", enabled: true, name: "Agent 2", reference: "agent_2" }
        ])
      end
    end

    context 'when record is invalid' do
      let(:foundational_agents_statuses) do
        [
          { 'reference' => foundational_chat_agent_1_ref, 'enabled' => false },
          { 'reference' => invalid_agent_reference, 'enabled' => true }
        ]
      end

      it 'is bad request' do
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']['foundational_agents_statuses']).to include('Foundational agents status records is invalid')
      end
    end
  end

  context 'duo_namespace_access_rules' do
    let_it_be(:namespace_a) { create(:group) }
    let_it_be(:namespace_b) { create(:group) }

    let(:duo_namespace_access_rules) do
      [
        { 'through_namespace' => { 'id' => namespace_a.id }, 'features' => %w[duo_classic duo_agent_platform] },
        { 'through_namespace' => { 'id' => namespace_b.id }, 'features' => %w[duo_agent_platform] }
      ]
    end

    let(:params) { { duo_namespace_access_rules: duo_namespace_access_rules } }

    context 'with valid params' do
      it 'creates instance accessible entity rules' do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(Ai::FeatureAccessRule.count).to eq(3)
      end

      context 'when features is empty' do
        let(:duo_namespace_access_rules) do
          [
            { 'through_namespace' => { 'id' => namespace_a.id }, 'features' => [] }
          ]
        end

        it 'deletes existing entity rules and does not create new ones' do
          create(:ai_instance_accessible_entity_rules, through_namespace_id: namespace_a.id)

          put api('/application/settings', admin, admin_mode: true), params: params

          expect(response).to have_gitlab_http_status(:ok)
          expect(Ai::FeatureAccessRule.count).to eq(0)
        end
      end
    end

    context 'with a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: namespace_a) }

      let(:duo_namespace_access_rules) do
        [{ 'through_namespace' => { 'id' => subgroup.id }, 'features' => %w[duo_classic] }]
      end

      before do
        stub_licensed_features(ai_features: true)
      end

      it 'creates the rule for the subgroup and returns it with its full path', :aggregate_failures do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(Ai::FeatureAccessRule.pluck(:through_namespace_id)).to contain_exactly(subgroup.id)
        expect(json_response['duo_namespace_access_rules']).to contain_exactly(
          'through_namespace' => { 'id' => subgroup.id, 'name' => subgroup.name, 'full_path' => subgroup.full_path },
          'features' => %w[duo_classic]
        )
      end
    end

    context 'with a namespace that is not a group' do
      let_it_be(:user_namespace) { create(:user_namespace) }

      let(:duo_namespace_access_rules) do
        [{ 'through_namespace' => { 'id' => user_namespace.id }, 'features' => %w[duo_classic] }]
      end

      it 'is bad request and keeps the existing rules', :aggregate_failures do
        existing = create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace: namespace_a)

        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']['duo_namespace_access_rules'].to_s).to include(
          'Through namespace must be a group'
        )
        expect(Ai::FeatureAccessRule.pluck(:id)).to contain_exactly(existing.id)
      end
    end

    context 'with the same namespace listed twice' do
      let(:duo_namespace_access_rules) do
        [
          { 'through_namespace' => { 'id' => namespace_a.id }, 'features' => %w[duo_classic] },
          { 'through_namespace' => { 'id' => namespace_a.id }, 'features' => %w[duo_classic] }
        ]
      end

      it 'is bad request and keeps the existing rules', :aggregate_failures do
        existing = create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace: namespace_b)

        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']['duo_namespace_access_rules']).to include(
          a_string_including('Accessible entity is listed more than once for the same namespace')
        )
        expect(Ai::FeatureAccessRule.pluck(:id)).to contain_exactly(existing.id)
      end
    end

    context 'with an invalid entity' do
      let(:duo_namespace_access_rules) do
        [
          { 'through_namespace' => { 'id' => namespace_a.id }, 'features' => %w[duo_classic duo_agent_platform] },
          { 'through_namespace' => { 'id' => namespace_b.id }, 'features' => %w[invalid_entity] }
        ]
      end

      it 'is bad request' do
        put api('/application/settings', admin, admin_mode: true), params: params

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']['duo_namespace_access_rules'].to_s).to include(
          'Accessible entity is not included in the list'
        )
      end
    end
  end

  context 'ci_telemetry_otel_endpoint setting', feature_category: :fleet_visibility do
    let(:otel_url) { 'https://otel-collector.example.com/v1/traces' }

    it 'includes ci_telemetry_otel_endpoint in the response' do
      get api(path, admin, admin_mode: true)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.keys).to include('ci_telemetry_otel_endpoint')
    end

    it 'allows updating ci_telemetry_otel_endpoint' do
      put api(path, admin, admin_mode: true),
        params: { ci_telemetry_otel_endpoint: otel_url }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['ci_telemetry_otel_endpoint']).to eq(otel_url)
    end

    context 'when ci_job_telemetry_settings feature flag is disabled' do
      before do
        stub_feature_flags(ci_job_telemetry_settings: false)
      end

      it 'does not include ci_telemetry_otel_endpoint in the response' do
        get api(path, admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.keys).not_to include('ci_telemetry_otel_endpoint')
      end

      it 'does not update ci_telemetry_otel_endpoint' do
        put api(path, admin, admin_mode: true),
          params: { ci_telemetry_otel_endpoint: otel_url }

        expect(response).to have_gitlab_http_status(:ok)
        expect(ApplicationSetting.current.ci_telemetry_otel_endpoint).to be_nil
      end
    end
  end

  context 'ci_job_telemetry_sampling_rate setting', feature_category: :fleet_visibility do
    it 'includes ci_job_telemetry_sampling_rate in the response' do
      get api(path, admin, admin_mode: true)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to have_key('ci_job_telemetry_sampling_rate')
    end

    it 'allows updating ci_job_telemetry_sampling_rate' do
      put api(path, admin, admin_mode: true),
        params: { ci_job_telemetry_sampling_rate: 0.5 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['ci_job_telemetry_sampling_rate']).to eq(0.5)
    end

    context 'when ci_job_telemetry_settings feature flag is disabled' do
      before do
        stub_feature_flags(ci_job_telemetry_settings: false)
      end

      it 'does not include ci_job_telemetry_sampling_rate in the response' do
        get api(path, admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).not_to have_key('ci_job_telemetry_sampling_rate')
      end

      it 'does not update ci_job_telemetry_sampling_rate' do
        put api(path, admin, admin_mode: true),
          params: { ci_job_telemetry_sampling_rate: 0.5 }

        expect(response).to have_gitlab_http_status(:ok)
        expect(ApplicationSetting.current.ci_job_telemetry_sampling_rate).to eq(0.0)
      end
    end
  end

  context 'duo_template_project_id setting', feature_category: :dap_code_review do
    let_it_be(:template_project) { create(:project) }

    context 'when ai_features license is available' do
      before do
        stub_licensed_features(ai_features: true)
        get api(path, admin, admin_mode: true)
      end

      it 'includes duo_template_project_id in the GET response' do
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.keys).to include('duo_template_project_id')
      end

      it 'allows setting duo_template_project_id' do
        put api(path, admin, admin_mode: true), params: { duo_template_project_id: template_project.id }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['duo_template_project_id']).to eq(template_project.id)
      end

      context 'on GitLab.com', :saas_gitlab_com_subscriptions do
        it 'does not include duo_template_project_id in the GET response' do
          get api(path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.keys).not_to include('duo_template_project_id')
        end

        it 'does not update duo_template_project_id' do
          expect { put api(path, admin, admin_mode: true), params: { duo_template_project_id: template_project.id } }
            .not_to change { ApplicationSetting.current.reload.duo_template_project_id }

          expect(response).to have_gitlab_http_status(:ok)
        end
      end
    end

    context 'when ai_features license is not available' do
      before do
        stub_licensed_features(ai_features: false)
        get api(path, admin, admin_mode: true)
      end

      it 'does not include duo_template_project_id in the GET response' do
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.keys).not_to include('duo_template_project_id')
      end

      it 'does not update duo_template_project_id' do
        expect { put api(path, admin, admin_mode: true), params: { duo_template_project_id: template_project.id } }
          .not_to change { ApplicationSetting.current.reload.duo_template_project_id }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  context 'duo_token_usage_tracking_enabled setting', feature_category: :duo_chat do
    before do
      stub_licensed_features(ai_features: true)
    end

    it 'allows setting duo_token_usage_tracking_enabled' do
      put api(path, admin, admin_mode: true), params: { duo_token_usage_tracking_enabled: false }

      expect(response).to have_gitlab_http_status(:ok)
      expect(::Ai::Setting.for_organization(default_organization).duo_token_usage_tracking_enabled).to be(false)
    end
  end

  context 'duo_workflow_file_attachments_enabled setting', feature_category: :chat_engine do
    before do
      stub_licensed_features(ai_features: true)
    end

    it 'allows setting duo_workflow_file_attachments_enabled' do
      put api(path, admin, admin_mode: true), params: { duo_workflow_file_attachments_enabled: false }

      expect(response).to have_gitlab_http_status(:ok)
      expect(::Ai::Setting.for_organization(default_organization).duo_workflow_file_attachments_enabled).to be(false)
    end
  end

  context 'Orbit rate limit settings', feature_category: :knowledge_graph do
    it 'updates the Orbit rate limits' do
      put api(path, admin, admin_mode: true), params: {
        orbit_query_limit: 120,
        orbit_indexing_status_limit: 40,
        orbit_item_counts_limit: 50,
        orbit_rate_limit_allowlist_raw: 'bot-user, admin-user'
      }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(
        'orbit_query_limit' => 120,
        'orbit_indexing_status_limit' => 40,
        'orbit_item_counts_limit' => 50,
        'orbit_rate_limit_allowlist_raw' => "bot-user\nadmin-user"
      )
    end
  end

  context 'Epic board move rate limit setting', feature_category: :planning_views do
    it 'updates epic_move_list_limit' do
      put api(path, admin, admin_mode: true), params: { epic_move_list_limit: 30 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['epic_move_list_limit']).to eq(30)
    end
  end

  context 'Preview billable user change rate limit setting', feature_category: :seat_cost_management do
    it 'updates preview_billable_user_change_limit' do
      put api(path, admin, admin_mode: true), params: { preview_billable_user_change_limit: 30 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['preview_billable_user_change_limit']).to eq(30)
    end
  end

  context 'Insights rate limit setting', feature_category: :value_stream_management do
    it 'updates insights_query_limit' do
      put api(path, admin, admin_mode: true), params: { insights_query_limit: 120 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['insights_query_limit']).to eq(120)
    end
  end

  context 'DAST limit settings', feature_category: :dynamic_application_security_testing do
    let(:settings) do
      {
        dast_configuration_show_limit: 10,
        scanned_resources_artifacts_count_limit: 100,
        scanned_resources_artifacts_size_limit_megabytes: 20,
        scanned_resources_csv_download_limit: 5,
        scanned_resources_pipelines_query_limit: 60
      }
    end

    it 'updates the DAST limit settings' do
      put api(path, admin, admin_mode: true), params: settings

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(settings.stringify_keys)
    end
  end

  context 'Vulnerability bulk dismissal rate limit settings', feature_category: :vulnerability_management do
    let(:settings) do
      {
        vulnerability_bulk_dismiss_per_minute_limit: 520,
        vulnerability_bulk_dismiss_per_hour_limit: 11_200
      }
    end

    it 'updates the vulnerability bulk dismissal rate limit settings' do
      put api(path, admin, admin_mode: true), params: settings

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(settings.stringify_keys)
    end
  end

  context 'Merge train removal rate limit setting', feature_category: :merge_trains do
    it 'updates merge_train_removal_limit_per_user' do
      put api(path, admin, admin_mode: true), params: { merge_train_removal_limit_per_user: 15 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['merge_train_removal_limit_per_user']).to eq(15)
    end
  end

  context 'Issue Analytics rate limit setting', feature_category: :devops_reports do
    it 'updates issues_analytics_limit' do
      put api(path, admin, admin_mode: true), params: { issues_analytics_limit: 120 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['issues_analytics_limit']).to eq(120)
    end
  end

  context 'GitLab Credits usage rate limit settings', feature_category: :consumables_cost_management do
    let(:usage_rate_limits) do
      {
        subscription_usage_per_minute_limit: 30,
        subscription_usage_per_hour_limit: 1_000,
        subscription_usage_per_day_limit: 4_000,
        budget_cap_update_per_minute_limit: 15,
        budget_cap_update_per_hour_limit: 100,
        budget_cap_update_per_day_limit: 2_000,
        credits_usage_per_minute_limit: 6,
        credits_usage_per_hour_limit: 30,
        credits_usage_per_day_limit: 300,
        ci_minutes_usage_projects_per_minute_limit: 6,
        ci_minutes_usage_projects_per_hour_limit: 60
      }
    end

    it 'updates the usage rate limits' do
      put api(path, admin, admin_mode: true), params: usage_rate_limits

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(usage_rate_limits.stringify_keys)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { subscription_usage_per_minute_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'payment form rate limit settings', feature_category: :subscription_management do
    let(:payment_form_rate_limits) do
      {
        subscriptions_payment_form_per_hour_limit: 40,
        subscriptions_validate_payment_method_per_hour_limit: 20
      }
    end

    it 'updates the payment form rate limits' do
      put api(path, admin, admin_mode: true), params: payment_form_rate_limits

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(payment_form_rate_limits.stringify_keys)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { subscriptions_payment_form_per_hour_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'trial and hand-raise lead rate limit settings', feature_category: :acquisition do
    let(:acquisition_rate_limits) { { trial_create_limit: 20, hand_raise_lead_create_limit: 30 } }

    it 'updates the rate limits' do
      put api(path, admin, admin_mode: true), params: acquisition_rate_limits

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(acquisition_rate_limits.stringify_keys)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { trial_create_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'bulk add-on seat assignment rate limit setting', feature_category: :seat_cost_management do
    it 'is disabled by default' do
      get api(path, admin, admin_mode: true)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['user_add_on_assignment_bulk_create_limit']).to eq(0)
    end

    it 'updates the limit' do
      put api(path, admin, admin_mode: true), params: { user_add_on_assignment_bulk_create_limit: 20 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['user_add_on_assignment_bulk_create_limit']).to eq(20)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { user_add_on_assignment_bulk_create_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'for billed users scan rate limit settings', feature_category: :seat_cost_management do
    let(:billed_users_scan_rate_limits) do
      {
        billed_users_scan_per_minute_limit: 30,
        billed_users_scan_per_hour_limit: 500,
        billed_users_scan_per_day_limit: 5_000,
        seat_usage_export_limit: 5
      }
    end

    it 'updates the billed users scan rate limits' do
      put api(path, admin, admin_mode: true), params: billed_users_scan_rate_limits

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(billed_users_scan_rate_limits.stringify_keys)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { billed_users_scan_per_minute_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'for the third-party agents direct access rate limit setting', feature_category: :ai_catalog_curation do
    it 'updates third_party_agents_direct_access_limit' do
      put api(path, admin, admin_mode: true), params: { third_party_agents_direct_access_limit: 30 }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['third_party_agents_direct_access_limit']).to eq(30)
    end

    it 'rejects a negative limit' do
      put api(path, admin, admin_mode: true), params: { third_party_agents_direct_access_limit: -1 }

      expect(response).to have_gitlab_http_status(:bad_request)
    end
  end

  context 'built_in_project_templates_enabled setting', feature_category: :source_code_management do
    let(:feature) { :built_in_project_templates_enabled }
    let(:settings) do
      {
        built_in_project_templates_enabled: false,
        lock_built_in_project_templates_enabled: true
      }
    end

    it_behaves_like 'settings for licensed features'

    context 'on gitlab.com', :saas_gitlab_com_subscriptions do
      let(:attribute_names) { settings.keys.map(&:to_s) }

      before do
        stub_licensed_features(feature => true)

        get api(path, admin, admin_mode: true)
      end

      it 'hides the attributes in the API' do
        expect(response).to have_gitlab_http_status(:ok)
        attribute_names.each do |attribute|
          expect(json_response.keys).not_to include(attribute)
        end
      end

      it 'does not update application settings' do
        expect { put api(path, admin, admin_mode: true), params: settings }
          .not_to change { ApplicationSetting.current.attributes.slice(*attribute_names) }
      end
    end
  end

  context 'AI Governance settings', feature_category: :ai_governance do
    let(:settings) do
      {
        ai_governance_enabled: true,
        lock_ai_governance_enabled: true,
        ai_audit_events_storage_enabled: true,
        lock_ai_audit_events_storage_enabled: true,
        ai_governance_dap_dashboard_enabled: true,
        lock_ai_governance_dap_dashboard_enabled: true,
        ai_governance_external_agents_dashboard_enabled: true,
        lock_ai_governance_external_agents_dashboard_enabled: true,
        ai_governance_mcp_auditing_enabled: true,
        lock_ai_governance_mcp_auditing_enabled: true
      }
    end

    it 'includes the settings in the GET response' do
      get api(path, admin, admin_mode: true)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(settings.keys.map(&:to_s).index_with(false))
    end

    it 'updates the settings and cascades the changed values' do
      expect(::AppConfig::CascadeDuoSettingsWorker).to receive(:perform_async)
        .with({
          'ai_audit_events_storage_enabled' => true,
          'ai_governance_enabled' => true,
          'ai_governance_dap_dashboard_enabled' => true,
          'ai_governance_external_agents_dashboard_enabled' => true,
          'ai_governance_mcp_auditing_enabled' => true
        })

      put api(path, admin, admin_mode: true), params: settings

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include(settings.stringify_keys)
      expect(ApplicationSetting.current.reload).to have_attributes(settings)
    end

    it 'rejects a non-boolean value' do
      put api(path, admin, admin_mode: true), params: { ai_governance_enabled: 'maybe' }

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    context 'when the ai_governance_settings_page feature flag is disabled' do
      let(:sub_settings) { Ai::Governance::SubSettings::SETTINGS_WITH_LOCKS.index_with(true) }

      before do
        stub_feature_flags(ai_governance_settings_page: false)
        get api(path, admin, admin_mode: true)
      end

      it 'ignores the AI Governance sub-settings' do
        expect { put api(path, admin, admin_mode: true), params: sub_settings }
          .not_to change { ApplicationSetting.current.reload.attributes.slice(*sub_settings.keys.map(&:to_s)) }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  context 'block_jwt_for_reclaimed_paths setting', feature_category: :secrets_management do
    before do
      get api(path, admin, admin_mode: true)
    end

    context 'when not on GitLab.com' do
      it 'includes block_jwt_for_reclaimed_paths in the GET response' do
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.keys).to include('block_jwt_for_reclaimed_paths')
      end

      it 'allows updating block_jwt_for_reclaimed_paths' do
        expect do
          put api(path, admin, admin_mode: true), params: { block_jwt_for_reclaimed_paths: false }
        end.to change { ApplicationSetting.current.reload.block_jwt_for_reclaimed_paths }.from(true).to(false)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    # NOTE: block_jwt_for_reclaimed_paths is intentionally present in the GET
    # response on GitLab.com because the CE entity exposes it unconditionally via
    # `expose(*exposed_attributes)`. Writes are blocked by `filter_attributes_using_license`
    # and the Admin UI hides the toggle via `unless Gitlab.com?`.
    context 'on GitLab.com', :saas_gitlab_com_subscriptions do
      it 'does not update block_jwt_for_reclaimed_paths' do
        expect do
          put api(path, admin, admin_mode: true), params: { block_jwt_for_reclaimed_paths: false }
        end.not_to change { ApplicationSetting.current.reload.ci_cd_settings['block_jwt_for_reclaimed_paths'] }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end
end
