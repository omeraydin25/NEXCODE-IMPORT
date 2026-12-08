# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :shared do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- application settings specs mutate instance AI settings stored on the default organization

  subject(:setting) { described_class.create_from_defaults }

  describe 'cyclical dependency ApplicationSetting <-> License' do
    before do
      described_class.delete_all # ensure no records exist
    end

    it 'does not depend on License.feature_available? check on creation' do
      expect(License).not_to receive(:feature_available?)
      described_class.create_from_defaults
    end
  end

  describe 'default values' do
    context 'with ELASTIC_URL environment variable set' do
      let(:elastic_url) { 'http://elastic:12345' }

      before do
        stub_env('ELASTIC_URL', elastic_url)
      end

      it { expect(setting.elasticsearch_url).to eq([URI.parse(elastic_url)]) }
    end

    describe 'elasticsearch jsonb_accessor fields with defaults' do
      it 'ensures all elasticsearch fields with defaults are included in .defaults', :aggregate_failures do
        # Get elasticsearch jsonb_accessor fields
        elasticsearch_fields_with_defaults = described_class.jsonb_defaults_mapping_for_elasticsearch

        defaults = described_class.defaults

        # Check that each elasticsearch field with a default is included in ApplicationSetting.defaults
        elasticsearch_fields_with_defaults.each do |field, expected_default|
          field_symbol = field.to_sym
          expect(defaults[field_symbol]).to eq(expected_default),
            "Expected '#{field}' default to be #{expected_default} but got #{defaults[field_symbol].inspect}"
        end
      end
    end

    it 'has correct default values' do
      is_expected.to have_attributes(
        allow_all_integrations: true,
        allow_group_owners_to_manage_ldap: true,
        allowed_integrations: [],
        anonymous_searches_allowed: true,
        default_search_scope: described_class::SEARCH_SCOPE_SYSTEM_DEFAULT,
        arkose_labs_data_exchange_enabled: true,
        arkose_labs_enabled: true,
        audit_events_api_limit: 200,
        project_audit_events_api_limit: 200,
        group_audit_events_api_limit: 200,
        auto_ban_user_on_excessive_projects_download: false,
        automatic_purchased_storage_allocation: false,
        built_in_project_templates_enabled: true,
        ci_requires_identity_verification_on_free_plan: true,
        ci_cd_catalog_projects_allowlist: [],
        credit_card_verification_enabled: true,
        cube_api_base_url: nil,
        cube_api_key: nil,
        custom_project_templates_group_id: nil,
        dashboard_limit: 0,
        dashboard_limit_enabled: false,
        default_project_deletion_protection: false,
        dependency_scanning_sbom_scan_api_upload_limit: 400,
        dependency_scanning_sbom_scan_api_download_limit: 6000,
        dial_code_phone_verification_transactions_daily_limit: 50,
        dial_code_phone_verification_transactions_daily_limit_overrides: {},
        disable_invite_members: false,
        disable_personal_access_tokens: false,
        disabled_direct_code_suggestions: false,
        enabled_instance_verbose_ai_logs: false,
        duo_chat_expiration_column: 'last_updated_at',
        duo_chat_expiration_days: 30,
        duo_custom_agents_enabled: true,
        lock_duo_custom_agents_enabled: false,
        duo_custom_flows_enabled: true,
        lock_duo_custom_flows_enabled: false,
        duo_external_agents_enabled: true,
        lock_duo_external_agents_enabled: false,
        ai_agent_governance_enforcement: 0,
        lock_ai_agent_governance_enforcement: false,
        duo_scheduled_triggers_enabled: true,
        lock_duo_scheduled_triggers_enabled: false,
        duo_code_suggestions_enabled: true,
        lock_duo_code_suggestions_enabled: false,
        duo_token_usage_retention_days: 1095,
        duo_workflow_oauth_application_id: nil,
        elastic_migration_worker_enabled: true,
        elasticsearch_analyzers_kuromoji_enabled: false,
        elasticsearch_analyzers_kuromoji_search: false,
        elasticsearch_analyzers_smartcn_enabled: false,
        elasticsearch_analyzers_smartcn_search: false,
        elasticsearch_aws: false,
        elasticsearch_aws_access_key: nil,
        elasticsearch_aws_region: 'us-east-1',
        elasticsearch_aws_role_arn: nil,
        elasticsearch_aws_secret_access_key: nil,
        elasticsearch_client_request_timeout: 0,
        elasticsearch_indexed_field_length_limit: 0,
        elasticsearch_indexed_file_size_limit_kb: 1024,
        elasticsearch_indexing_timeout_minutes: 30,
        elasticsearch_indexing: false,
        elasticsearch_limit_indexing: false,
        elasticsearch_max_bulk_concurrency: 10,
        elasticsearch_max_bulk_size_mb: 10,
        elasticsearch_max_code_indexing_concurrency: 30,
        elasticsearch_password: nil,
        elasticsearch_pause_indexing: false,
        elasticsearch_advanced_search_pause_indexing: false,
        active_context_pause_indexing: false,
        elasticsearch_prefix: 'gitlab',
        elasticsearch_requeue_workers: false,
        elasticsearch_retry_on_failure: 0,
        elasticsearch_search: false,
        elasticsearch_username: nil,
        elasticsearch_worker_number_of_shards: 2,
        elasticsearch_code_scope: true,
        email_additional_text: nil,
        enforce_namespace_storage_limit: false,
        epic_move_list_limit: 200,
        fetch_observability_alerts_from_cloud: true,
        future_subscriptions: [],
        geo_node_allowed_ips: '0.0.0.0/0, ::/0',
        git_rate_limit_users_alertlist: [],
        git_rate_limit_users_allowlist: [],
        git_two_factor_session_expiry: 15,
        global_search_block_anonymous_searches_enabled: false,
        global_search_code_enabled: true,
        global_search_commits_enabled: true,
        global_search_groups_enabled: true,
        global_search_work_items_enabled: true,
        global_search_limited_indexing_enabled: false,
        global_search_merge_requests_enabled: true,
        global_search_notes_enabled: true,
        global_search_snippet_titles_enabled: true,
        global_search_users_enabled: true,
        global_search_wiki_enabled: true,
        globally_allowed_ips: '',
        hard_phone_verification_transactions_daily_limit: 20_000,
        insights_query_limit: 0,
        dast_configuration_show_limit: 0,
        scanned_resources_artifacts_count_limit: 0,
        scanned_resources_artifacts_size_limit_megabytes: 0,
        scanned_resources_csv_download_limit: 0,
        scanned_resources_pipelines_query_limit: 0,
        vulnerability_bulk_dismiss_per_minute_limit: 0,
        vulnerability_bulk_dismiss_per_hour_limit: 0,
        instance_level_ai_beta_features_enabled: false,
        issues_analytics_limit: 60,
        license_usage_data_exported: false,
        lock_memberships_to_ldap: false,
        lock_memberships_to_saml: false,
        lock_model_prompt_cache_enabled: false,
        maintenance_mode: false,
        max_github_response_json_value_count: 250_000,
        max_github_response_size_limit: 8,
        max_http_decompressed_size: 100,
        max_http_response_json_depth: 32,
        max_http_response_json_structural_chars: 1_000_000,
        max_http_response_xml_structural_chars: 250_000,
        max_http_response_csv_structural_chars: 250_000,
        max_http_response_size_limit: 100,
        max_number_of_repository_downloads_within_time_period: 0,
        max_number_of_repository_downloads: 0,
        max_personal_access_token_lifetime: nil,
        max_ssh_key_lifetime: nil,
        merge_train_removal_limit_per_user: 30,
        mirror_capacity_threshold: Settings.gitlab['mirror_capacity_threshold'],
        mirror_max_capacity: Settings.gitlab['mirror_max_capacity'],
        mirror_max_delay: Settings.gitlab['mirror_max_delay'],
        model_prompt_cache_enabled: true,
        orbit_auto_index_root_namespace: false,
        orbit_dap_enabled_by_default: true,
        orbit_indexing_status_limit: 30,
        orbit_item_counts_limit: 30,
        orbit_query_limit: 60,
        subscription_usage_per_minute_limit: 300,
        subscription_usage_per_hour_limit: 10_000,
        subscription_usage_per_day_limit: 40_000,
        budget_cap_update_per_minute_limit: 150,
        budget_cap_update_per_hour_limit: 1_000,
        budget_cap_update_per_day_limit: 20_000,
        subscriptions_payment_form_per_hour_limit: 35,
        subscriptions_validate_payment_method_per_hour_limit: 10,
        credits_usage_per_minute_limit: 60,
        credits_usage_per_hour_limit: 300,
        credits_usage_per_day_limit: 3_000,
        ci_minutes_usage_projects_per_minute_limit: 60,
        ci_minutes_usage_projects_per_hour_limit: 600,
        trial_create_limit: 10,
        hand_raise_lead_create_limit: 10,
        user_add_on_assignment_bulk_create_limit: 0,
        billed_users_scan_per_minute_limit: 500,
        billed_users_scan_per_hour_limit: 2_500,
        billed_users_scan_per_day_limit: 20_000,
        seat_usage_export_limit: 10,
        orbit_rate_limit_allowlist: [],
        phone_verification_enabled: true,
        pipeline_execution_policies_per_configuration_limit: 5,
        policy_store_experiment_enabled: false,
        preview_billable_user_change_limit: 0,
        product_analytics_configurator_connection_string: nil,
        product_analytics_data_collector_host: nil,
        product_analytics_enabled: false,
        receptive_cluster_agents_enabled: false,
        repository_size_limit: 0,
        scan_execution_policies_action_limit: 0,
        scan_execution_policies_schedule_limit: 0,
        seat_control: 0,
        secret_detection_revocation_token_types_url: nil,
        secret_detection_service_auth_token: nil,
        secret_detection_service_url: '',
        secret_detection_token_revocation_enabled: false,
        secret_detection_token_revocation_token: nil,
        secret_detection_token_revocation_url: nil,
        security_approval_policies_limit: 5,
        soft_phone_verification_transactions_daily_limit: 16_000,
        telesign_intelligence_enabled: true,
        third_party_agents_direct_access_limit: 50,
        unverified_account_group_creation_limit: 2,
        virtual_registries_endpoints_api_limit: 4000,
        zoekt_auto_index_root_namespace: false,
        zoekt_cache_response: true,
        zoekt_cpu_to_tasks_ratio: 1.0,
        zoekt_indexing_enabled: false,
        zoekt_indexing_parallelism: 1,
        zoekt_indexing_paused: false,
        zoekt_max_restarts_15m: Search::Zoekt::Settings::DEFAULT_MAX_RESTARTS_15M,
        zoekt_initial_indexing_limit: Search::Zoekt::Settings::DEFAULT_INITIAL_INDEXING_LIMIT,
        zoekt_rollout_batch_size: 32,
        zoekt_rollout_retry_interval: Search::Zoekt::Settings::DEFAULT_ROLLOUT_RETRY_INTERVAL,
        zoekt_trigram_max: Search::Zoekt::Settings::DEFAULT_TRIGRAM_MAX,
        zoekt_lost_node_threshold: Search::Zoekt::Settings::DEFAULT_LOST_NODE_THRESHOLD,
        zoekt_search_enabled: false,
        enforce_pipl_compliance: false,
        project_secrets_limit: 100,
        group_secrets_limit: 500
      )
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:file_template_project).class_name('Project') }
    it { is_expected.to belong_to(:workspaces_oauth_application).class_name('Doorkeeper::Application') }
  end

  describe 'callbacks' do
    describe '#remove_code_data_from_elasticsearch', feature_category: :global_search do
      context 'when elasticsearch_code_scope is opted out(true -> false)' do
        before do
          setting.elasticsearch_code_scope = true
          setting.save!(validate: false)
        end

        it 'calls Search::Elastic::DeleteWorker' do
          expect(Search::Elastic::DeleteWorker).to receive(:perform_async).with('task' => 'delete_all_blobs')

          setting.update!(elasticsearch_code_scope: false) # opted out
          expect(setting.reload.elasticsearch_code_scope).to be false
        end

        context 'when some other setting is also changed' do
          it 'calls Search::Elastic::DeleteWorker' do
            expect(Search::Elastic::DeleteWorker).to receive(:perform_async).with('task' => 'delete_all_blobs')

            setting.update!(elasticsearch_code_scope: false, elasticsearch_retry_on_failure: 3)
            expect(setting.reload.elasticsearch_code_scope).to be false
          end
        end
      end

      context 'when elasticsearch_code_scope is opted in(false -> true)' do
        before do
          setting.elasticsearch_code_scope = false
          setting.save!(validate: false)
        end

        it 'does not call Search::Elastic::DeleteWorker' do
          expect(Search::Elastic::DeleteWorker).not_to receive(:perform_async)

          setting.update!(elasticsearch_code_scope: true) # opted in
          expect(setting.reload.elasticsearch_code_scope).to be true
        end
      end

      context 'when elasticsearch_code_scope setting is untouched' do
        context 'when current elasticsearch_code_scope is true' do
          before do
            setting.elasticsearch_code_scope = true
            setting.save!(validate: false)
          end

          it 'does not call Search::Elastic::DeleteWorker' do
            expect(Search::Elastic::DeleteWorker).not_to receive(:perform_async)

            setting.update!(elasticsearch_retry_on_failure: 5)
          end
        end

        context 'when current elasticsearch_code_scope is false' do
          before do
            setting.elasticsearch_code_scope = false
            setting.save!(validate: false)
          end

          it 'does not call Search::Elastic::DeleteWorker' do
            expect(Search::Elastic::DeleteWorker).not_to receive(:perform_async)

            setting.update!(elasticsearch_retry_on_failure: 5)
          end
        end
      end
    end

    describe '#schedule_orbit_auto_index', feature_category: :knowledge_graph do
      context 'when orbit_auto_index_root_namespace is enabled (false -> true)' do
        before do
          setting.update!(orbit_auto_index_root_namespace: false)
        end

        it 'enqueues the AutoIndexWorker' do
          expect(::Analytics::KnowledgeGraph::AutoIndexWorker).to receive(:perform_async)

          setting.update!(orbit_auto_index_root_namespace: true)
        end

        context 'when some other setting is also changed' do
          it 'enqueues the AutoIndexWorker' do
            expect(::Analytics::KnowledgeGraph::AutoIndexWorker).to receive(:perform_async)

            setting.update!(orbit_auto_index_root_namespace: true, elasticsearch_retry_on_failure: 3)
          end
        end

        context 'when the whole orbit_settings hash is assigned' do
          it 'enqueues the AutoIndexWorker' do
            expect(::Analytics::KnowledgeGraph::AutoIndexWorker).to receive(:perform_async)

            setting.orbit_settings = { 'orbit_auto_index_root_namespace' => true }
            setting.save!
          end
        end
      end

      context 'when orbit_auto_index_root_namespace is disabled (true -> false)' do
        before do
          setting.update!(orbit_auto_index_root_namespace: true)
        end

        it 'does not enqueue the AutoIndexWorker' do
          expect(::Analytics::KnowledgeGraph::AutoIndexWorker).not_to receive(:perform_async)

          setting.update!(orbit_auto_index_root_namespace: false)
        end
      end

      context 'when orbit_auto_index_root_namespace is untouched' do
        before do
          setting.update!(orbit_auto_index_root_namespace: true)
        end

        it 'does not enqueue the AutoIndexWorker' do
          expect(::Analytics::KnowledgeGraph::AutoIndexWorker).not_to receive(:perform_async)

          setting.update!(elasticsearch_retry_on_failure: 5)
        end
      end
    end

    describe '#track_restricted_access_disabled_self_managed', feature_category: :seat_cost_management do
      context 'on update' do
        before do
          setting.update!(seat_control: described_class::SEAT_CONTROL_BLOCK_OVERAGES)
        end

        it 'tracks restricted_access_disabled event when seat_control changes to off' do
          expect(Gitlab::InternalEvents).to receive(:track_event).with(
            'restricted_access_disabled',
            additional_properties: hash_including(seat_count: nil)
          )

          setting.update!(seat_control: described_class::SEAT_CONTROL_OFF)
        end

        it 'does not track event when other attributes change' do
          expect(Gitlab::InternalEvents).not_to receive(:track_event)

          setting.update!(elasticsearch_retry_on_failure: 5)
        end
      end

      context 'on create' do
        it 'does not track event' do
          expect(Gitlab::InternalEvents).not_to receive(:track_event)

          described_class.create_from_defaults
        end
      end
    end

    describe '#track_restricted_access_enabled_self_managed', feature_category: :seat_cost_management do
      context 'on update' do
        before do
          setting.update!(seat_control: described_class::SEAT_CONTROL_OFF)
        end

        it 'tracks restricted_access_enabled event when seat_control changes to block_overages' do
          expect(Gitlab::InternalEvents).to receive(:track_event).with(
            'restricted_access_enabled',
            additional_properties: hash_including(seat_count: nil)
          )

          setting.update!(seat_control: described_class::SEAT_CONTROL_BLOCK_OVERAGES)
        end

        it 'does not track event when other attributes change' do
          expect(Gitlab::InternalEvents).not_to receive(:track_event)

          setting.update!(elasticsearch_retry_on_failure: 5)
        end
      end

      context 'on create' do
        it 'does not track event' do
          expect(Gitlab::InternalEvents).not_to receive(:track_event)

          described_class.create_from_defaults
        end
      end
    end
  end

  describe '#allowed_integrations_raw=' do
    before do
      setting.allowed_integrations_raw = '["asana","jira"]'
    end

    it 'sets allowed_integrations' do
      expect(setting.allowed_integrations).to contain_exactly('asana', 'jira')
    end
  end

  context 'with deeply nested JSON payload' do
    it 'raises JSON::ParserError' do
      deeply_nested = "#{'{"a":' * 33}1#{'}' * 33}"

      expect { setting.allowed_integrations_raw = deeply_nested }
        .to raise_error(JSON::ParserError)
    end
  end

  context 'with oversized JSON payload' do
    it 'raises JSON::ParserError' do
      oversized = "[\"#{'a' * 21.megabytes}\"]"

      expect { setting.allowed_integrations_raw = oversized }
        .to raise_error(JSON::ParserError)
    end
  end

  context 'with nil input' do
    it 'sets allowed_integrations to nil' do
      setting.allowed_integrations_raw = nil

      expect(setting.allowed_integrations).to be_nil
    end
  end

  describe '#seat_control_user_cap?' do
    context 'when seat_control is set to user cap' do
      before do
        setting.seat_control = described_class::SEAT_CONTROL_USER_CAP
      end

      it 'returns true' do
        expect(setting.seat_control_user_cap?).to be true
      end
    end

    context 'when seat_control is off' do
      before do
        setting.seat_control = described_class::SEAT_CONTROL_OFF
      end

      it 'returns false' do
        expect(setting.seat_control_user_cap?).to be false
      end
    end
  end

  describe '#should_check_namespace_plan?', feature_category: :groups_and_projects do
    before do
      stub_application_setting(check_namespace_plan: check_namespace_plan_column)
      allow(::Gitlab).to receive(:org_or_com?) { gl_com }

      # This stub was added in order to force a fallback to Gitlab.org_or_com?
      # call testing.
      # Gitlab.org_or_com? responds to `false` on test envs
      # and we want to make sure we're still testing
      # should_check_namespace_plan? method through the test-suite (see
      # https://gitlab.com/gitlab-org/gitlab-foss/merge_requests/18461#note_69322821).
      allow(Rails).to receive_message_chain(:env, :development?).and_return(false)
      allow(Rails).to receive_message_chain(:env, :test?).and_return(false)
      allow(Rails).to receive_message_chain(:env, :production?).and_return(false)
    end

    subject { setting.should_check_namespace_plan? }

    context 'when check_namespace_plan true AND on GitLab.com' do
      let(:check_namespace_plan_column) { true }
      let(:gl_com) { true }

      it 'returns true' do
        is_expected.to be true
      end
    end

    context 'when check_namespace_plan true AND NOT on GitLab.com' do
      let(:check_namespace_plan_column) { true }
      let(:gl_com) { false }

      it 'returns false' do
        is_expected.to be false
      end
    end

    context 'when check_namespace_plan false AND on GitLab.com' do
      let(:check_namespace_plan_column) { false }
      let(:gl_com) { true }

      it 'returns false' do
        is_expected.to be false
      end
    end
  end

  describe '#repository_size_limit column', feature_category: :source_code_management do
    it 'support values up to 8 exabytes' do
      setting.update_column(:repository_size_limit, 8.exabytes - 1)

      setting.reload

      expect(setting.repository_size_limit).to eql(8.exabytes - 1)
    end
  end

  describe 'custom project templates', feature_category: :groups_and_projects do
    let(:group) { create(:group) }
    let(:projects) { create_list(:project, 3, namespace: group) }

    before do
      setting.update_column(:custom_project_templates_group_id, group.id)

      setting.reload
    end

    context 'when custom_project_templates feature is enabled' do
      before do
        stub_licensed_features(custom_project_templates: true)
      end

      describe '#custom_project_templates_enabled?' do
        it 'returns true' do
          expect(setting.custom_project_templates_enabled?).to be_truthy
        end
      end

      describe '#custom_project_template_id' do
        it 'returns group id' do
          expect(setting.custom_project_templates_group_id).to eq group.id
        end
      end

      describe '#available_custom_project_templates' do
        it 'returns group projects' do
          expect(setting.available_custom_project_templates).to match_array(projects)
        end

        it 'returns an empty array if group is not set' do
          allow(setting).to receive(:custom_project_template_id).and_return(nil)

          expect(setting.available_custom_project_templates).to eq []
        end
      end
    end

    context 'when custom_project_templates feature is disabled' do
      before do
        stub_licensed_features(custom_project_templates: false)
      end

      describe '#custom_project_templates_enabled?' do
        it 'returns false' do
          expect(setting.custom_project_templates_enabled?).to be false
        end
      end

      describe '#custom_project_template_id' do
        it 'returns nil' do
          expect(setting.custom_project_templates_group_id).to be_nil
        end
      end

      describe '#available_custom_project_templates' do
        it 'returns an empty relation' do
          expect(setting.available_custom_project_templates).to be_empty
        end
      end
    end
  end

  describe '#instance_review_permitted?', feature_category: :onboarding do
    subject(:instance_review_permitted?) { setting.instance_review_permitted? }

    context 'for instances with a valid license' do
      before do
        license = create(:license, plan: ::License::PREMIUM_PLAN)
        allow(License).to receive(:current).and_return(license)
      end

      it 'is not permitted' do
        expect(instance_review_permitted?).to be_falsey
      end
    end

    context 'for instances without a valid license' do
      before do
        allow(License).to receive(:current).and_return(nil)
        allow(Rails.cache).to receive(:fetch).and_return(
          ::ApplicationSetting::INSTANCE_REVIEW_MIN_USERS + users_over_minimum
        )
      end

      where(users_over_minimum: [-1, 0, 1])

      with_them do
        it { is_expected.to be(users_over_minimum >= 0) }
      end
    end
  end

  describe '#max_personal_access_token_lifetime_from_now', feature_category: :user_management do
    subject(:max_personal_access_token_lifetime_from_now) { setting.max_personal_access_token_lifetime_from_now }

    let(:days_from_now) { nil }

    before do
      stub_application_setting(max_personal_access_token_lifetime: days_from_now)
    end

    context 'when max_personal_access_token_lifetime is defined' do
      let(:days_from_now) { 30 }

      it 'is a date time' do
        expect(max_personal_access_token_lifetime_from_now).to be_a Date
      end

      it 'is in the future' do
        expect(max_personal_access_token_lifetime_from_now).to be > Date.current
      end

      it 'is in days_from_now' do
        expect((max_personal_access_token_lifetime_from_now.to_date - Date.current).to_i).to eq days_from_now
      end
    end

    context 'when max_personal_access_token_lifetime is nil' do
      it 'is nil' do
        expect(max_personal_access_token_lifetime_from_now).to be_nil
      end
    end
  end

  describe 'updates to max_personal_access_token_lifetime', feature_category: :user_management do
    context 'without personal_access_token_expiration_policy licensed' do
      before do
        stub_licensed_features(personal_access_token_expiration_policy: false)
      end

      it "doesn't call the update lifetime service" do
        expect(::PersonalAccessTokens::Instance::UpdateLifetimeService).not_to receive(:new)

        setting.save!
      end
    end

    context 'with personal_access_token_expiration_policy licensed' do
      before do
        setting.max_personal_access_token_lifetime = 30
        stub_licensed_features(personal_access_token_expiration_policy: true)
      end

      it 'executes the update lifetime service' do
        expect_next_instance_of(::PersonalAccessTokens::Instance::UpdateLifetimeService) do |service|
          expect(service).to receive(:execute)
        end

        setting.save!
      end
    end
  end

  describe '#compliance_frameworks', feature_category: :compliance_management do
    it 'sorts the list' do
      setting.compliance_frameworks = [5, 4, 1, 3, 2]

      expect(setting.compliance_frameworks).to eq([1, 2, 3, 4, 5])
    end

    it 'removes duplicates' do
      setting.compliance_frameworks = [1, 2, 2, 3, 3, 3]

      expect(setting.compliance_frameworks).to eq([1, 2, 3])
    end

    it 'sets empty values' do
      setting.compliance_frameworks = [""]

      expect(setting.compliance_frameworks).to eq([])
    end
  end

  describe 'maintenance mode setting', feature_category: :geo_replication do
    it 'defaults to false' do
      expect(setting.maintenance_mode).to be false
    end
  end

  describe "#max_ssh_key_lifetime_from_now", :freeze_time, feature_category: :system_access do
    subject(:max_ssh_key_lifetime_from_now) { setting.max_ssh_key_lifetime_from_now }

    let(:days_from_now) { nil }

    before do
      stub_application_setting(max_ssh_key_lifetime: days_from_now)
    end

    context 'when max_ssh_key_lifetime is defined' do
      let(:days_from_now) { 30 }

      it 'is a date time' do
        is_expected.to be_a Time
      end

      it 'is in the future' do
        is_expected.to be_future
      end

      it 'is in days_from_now' do
        expect(max_ssh_key_lifetime_from_now.to_date - Time.zone.today).to eq days_from_now
      end
    end

    context 'when max_ssh_key_lifetime is nil' do
      it 'is nil' do
        is_expected.to be_nil
      end
    end
  end

  describe '#lock_memberships_to_ldap_or_saml?', feature_category: :system_access do
    where(:ldap_lock, :saml_lock, :result) do
      false | false | false
      true  | false | true
      false | true  | true
      true  | true  | true
    end

    with_them do
      before do
        setting.update!(lock_memberships_to_ldap: ldap_lock, lock_memberships_to_saml: saml_lock)
      end

      it { expect(setting.lock_memberships_to_ldap_or_saml?).to be(result) }
    end
  end

  describe '#personal_access_tokens_disabled?', feature_category: :user_management do
    subject { setting.personal_access_tokens_disabled? }

    context 'when disable_personal_access_tokens feature is available' do
      before do
        stub_licensed_features(disable_personal_access_tokens: true)
      end

      context 'when personal access tokens are disabled' do
        before do
          stub_application_setting(disable_personal_access_tokens: true)
        end

        it { is_expected.to be true }
      end

      context 'when personal access tokens are not disabled' do
        it { is_expected.to be false }
      end
    end
  end

  describe '#disable_feed_token', feature_category: :user_management do
    subject { setting.disable_feed_token }

    before do
      setting.update!(disable_feed_token: false)
    end

    context 'when personal access tokens are disabled' do
      before do
        stub_licensed_features(disable_personal_access_tokens: true)
        stub_application_setting(disable_personal_access_tokens: true)
      end

      it { is_expected.to be true }
    end

    context 'when personal access tokens are enabled' do
      it { is_expected.to be false }
    end
  end

  describe 'ClickHouseForAnalyticsEnabledEvent publishing' do
    it 'publishes the event when use_clickhouse_for_analytics is changed to enabled', :freeze_time do
      setting.update!(use_clickhouse_for_analytics: false)
      expect do
        setting.update!(use_clickhouse_for_analytics: true)
      end.to publish_event(::Analytics::ClickHouseForAnalyticsEnabledEvent)
                     .with(enabled_at: Time.current.iso8601)
    end

    it 'does not publish the event when use_clickhouse_for_analytics is changed to disabled' do
      setting.update!(use_clickhouse_for_analytics: true)
      expect do
        setting.update!(use_clickhouse_for_analytics: false)
      end.not_to publish_event(::Analytics::ClickHouseForAnalyticsEnabledEvent)
    end

    it 'does not publish the event when use_clickhouse_for_analytics is not changed' do
      setting.update!(use_clickhouse_for_analytics: true)
      expect do
        setting.update!(use_clickhouse_for_analytics: true)
      end.not_to publish_event(::Analytics::ClickHouseForAnalyticsEnabledEvent)
    end
  end

  describe '#orbit_rate_limit_allowlist_raw=', feature_category: :knowledge_graph do
    it 'sets the allowlist from a comma- or newline-separated string' do
      setting.orbit_rate_limit_allowlist_raw = "bot-user, admin-user\nother-user"

      expect(setting.orbit_rate_limit_allowlist).to eq(%w[bot-user admin-user other-user])
      expect(setting.orbit_rate_limit_allowlist_raw).to eq("bot-user\nadmin-user\nother-user")
    end
  end

  describe '#ci_cd_catalog_projects_allowlist_raw' do
    it 'returns the allowlist as a newline-separated string' do
      setting.ci_cd_catalog_projects_allowlist = ['gitlab-org/project1', 'gitlab-org/.*']

      expect(setting.ci_cd_catalog_projects_allowlist_raw).to eq("gitlab-org/project1\ngitlab-org/.*")
    end

    it 'returns nil when allowlist is empty' do
      setting.ci_cd_catalog_projects_allowlist = []

      expect(setting.ci_cd_catalog_projects_allowlist_raw).to eq("")
    end
  end

  describe '#ci_cd_catalog_projects_allowlist_raw=' do
    it 'sets the allowlist from a newline-separated string' do
      setting.ci_cd_catalog_projects_allowlist_raw = "gitlab-org/project1\ngitlab-org/.*"

      expect(setting.ci_cd_catalog_projects_allowlist).to match_array(['gitlab-org/project1', 'gitlab-org/.*'])
    end

    it 'handles comma-separated values' do
      setting.ci_cd_catalog_projects_allowlist_raw = "gitlab-org/project1, gitlab-org/project2"

      expect(setting.ci_cd_catalog_projects_allowlist).to match_array(['gitlab-org/project1', 'gitlab-org/project2'])
    end

    it 'removes empty entries and duplicates' do
      setting.ci_cd_catalog_projects_allowlist_raw = "gitlab-org/project1\n\ngitlab-org/project1"

      expect(setting.ci_cd_catalog_projects_allowlist).to eq(['gitlab-org/project1'])
    end
  end

  describe '#security_mr_report_cache_lifetime_minutes', feature_category: :vulnerability_management do
    context 'when value is not set in the database' do
      before do
        setting.security_and_compliance_settings =
          setting.security_and_compliance_settings.except('security_mr_report_cache_lifetime_minutes')
      end

      it 'returns the default of 10 minutes' do
        expect(setting.security_mr_report_cache_lifetime_minutes).to eq(10)
      end
    end

    context 'when value is set in the database' do
      before do
        setting.security_mr_report_cache_lifetime_minutes = 45
      end

      it 'returns the configured value' do
        expect(setting.security_mr_report_cache_lifetime_minutes).to eq(45)
      end
    end
  end

  describe '#duo_agent_platform_enabled', feature_category: :duo_agent_platform do
    it 'defaults to true via the default organization Ai::Setting record' do
      expect(setting.duo_agent_platform_enabled).to be(true)
    end

    it 'writes through to the default organization Ai::Setting record' do
      setting.duo_agent_platform_enabled = false

      expect(::Ai::Setting.for_organization(default_organization).duo_agent_platform_enabled).to be(false)
    end
  end

  describe '#ai_audit_events_streaming_enabled', feature_category: :audit_events do
    it 'reads from the default organization Ai::Setting record' do
      ::Ai::Setting.for_organization(default_organization).update!(ai_audit_events_streaming_enabled: true)

      expect(setting.ai_audit_events_streaming_enabled).to be(true)
    end

    it 'writes through to the default organization Ai::Setting record' do
      setting.ai_audit_events_streaming_enabled = true

      expect(::Ai::Setting.for_organization(default_organization).ai_audit_events_streaming_enabled).to be(true)
    end
  end

  describe '#duo_token_usage_tracking_enabled', feature_category: :duo_chat do
    it 'defaults to true' do
      expect(setting.duo_token_usage_tracking_enabled).to be(true)
    end

    it 'reads from the default organization Ai::Setting record' do
      ::Ai::Setting.for_organization(default_organization).update!(duo_token_usage_tracking_enabled: false)

      expect(setting.duo_token_usage_tracking_enabled).to be(false)
    end

    it 'writes through to the default organization Ai::Setting record' do
      setting.duo_token_usage_tracking_enabled = false

      expect(::Ai::Setting.for_organization(default_organization).duo_token_usage_tracking_enabled).to be(false)
    end
  end

  describe '#duo_workflow_file_attachments_enabled', feature_category: :chat_engine do
    it 'defaults to true' do
      expect(setting.duo_workflow_file_attachments_enabled).to be(true)
    end

    it 'reads from the default organization Ai::Setting record' do
      ::Ai::Setting.for_organization(default_organization).update!(duo_workflow_file_attachments_enabled: false)

      expect(setting.duo_workflow_file_attachments_enabled).to be(false)
    end

    it 'writes through to the default organization Ai::Setting record' do
      setting.duo_workflow_file_attachments_enabled = false

      expect(::Ai::Setting.for_organization(default_organization).duo_workflow_file_attachments_enabled).to be(false)
    end
  end

  describe '#security_scan_stale_after_days', feature_category: :vulnerability_management do
    context 'when value is not set in the database' do
      before do
        setting.security_and_compliance_settings =
          setting.security_and_compliance_settings.except('security_scan_stale_after_days')
      end

      context 'on GitLab.com' do
        before do
          allow(Gitlab).to receive(:com?).and_return(true)
        end

        it 'returns the GitLab.com default of 30 days' do
          expect(setting.security_scan_stale_after_days).to eq(30)
        end
      end

      context 'on self-managed instances' do
        before do
          allow(Gitlab).to receive(:com?).and_return(false)
        end

        it 'returns the self-managed default of 90 days' do
          expect(setting.security_scan_stale_after_days).to eq(90)
        end
      end
    end

    context 'when value is set in the database' do
      before do
        setting.security_scan_stale_after_days = 45
      end

      it 'returns the configured value' do
        expect(setting.security_scan_stale_after_days).to eq(45)
      end

      context 'on GitLab.com' do
        before do
          allow(Gitlab).to receive(:com?).and_return(true)
        end

        it 'returns the configured value instead of the default' do
          expect(setting.security_scan_stale_after_days).to eq(45)
        end
      end
    end
  end

  describe '#vac_project_ids', feature_category: :software_composition_analysis do
    it 'stores project IDs as an array in security_and_compliance_settings' do
      setting.vac_project_ids = [1, 2, 3]
      setting.save!

      expect(setting.reload.vac_project_ids).to match_array([1, 2, 3])
      expect(setting.security_and_compliance_settings['vac_project_ids']).to match_array([1, 2, 3])
    end

    it 'defaults to an empty array' do
      expect(setting.vac_project_ids).to eq([])
    end
  end

  describe '#vac_project_ids_raw', feature_category: :software_composition_analysis do
    it 'converts array to newline-separated string for display' do
      setting.vac_project_ids = [10, 20, 30]
      expect(setting.vac_project_ids_raw).to eq("10\n20\n30")
    end

    it 'returns empty string for empty array' do
      setting.vac_project_ids = []
      expect(setting.vac_project_ids_raw).to eq('')
    end
  end

  describe '#vac_project_ids_raw=', feature_category: :software_composition_analysis do
    it 'parses comma-separated values' do
      setting.vac_project_ids_raw = '100, 200, 300'
      expect(setting.vac_project_ids).to match_array([100, 200, 300])
    end

    it 'parses newline-separated values' do
      setting.vac_project_ids_raw = "400\n500\n600"
      expect(setting.vac_project_ids).to match_array([400, 500, 600])
    end

    it 'parses mixed format (commas, newlines, spaces)' do
      setting.vac_project_ids_raw = "700,800\n900, 1000  \n  1100"
      expect(setting.vac_project_ids).to match_array([700, 800, 900, 1000, 1100])
    end

    it 'filters out non-numeric values' do
      setting.vac_project_ids_raw = '1, abc, 2, xyz, 3'
      expect(setting.vac_project_ids).to match_array([1, 2, 3])
    end

    it 'filters out zeros' do
      setting.vac_project_ids_raw = '0, 1, 0, 2'
      expect(setting.vac_project_ids).to match_array([1, 2])
    end
  end

  describe '#sms_cost_restricted_dial_codes', feature_category: :instance_resiliency do
    it 'defaults to an empty array' do
      expect(setting.sms_cost_restricted_dial_codes).to eq([])
    end
  end

  describe '#sms_cost_restricted_dial_codes_raw', feature_category: :instance_resiliency do
    it 'converts array to newline-separated string for display' do
      setting.sms_cost_restricted_dial_codes = [1, 44, 92]
      expect(setting.sms_cost_restricted_dial_codes_raw).to eq("1\n44\n92")
    end

    it 'returns empty string for empty array' do
      setting.sms_cost_restricted_dial_codes = []
      expect(setting.sms_cost_restricted_dial_codes_raw).to eq('')
    end
  end

  describe '#sms_cost_restricted_dial_codes_raw=', feature_category: :instance_resiliency do
    it 'parses mixed format (commas, newlines, spaces)' do
      setting.sms_cost_restricted_dial_codes_raw = "1,44\n92, 234  \n  880"
      expect(setting.sms_cost_restricted_dial_codes).to match_array([1, 44, 92, 234, 880])
    end

    it 'keeps non-numeric values as zero so they fail validation', :aggregate_failures do
      setting.sms_cost_restricted_dial_codes_raw = '1, abc, 44'

      expect(setting.sms_cost_restricted_dial_codes).to match_array([1, 0, 44])
      expect(setting).not_to be_valid
      expect(setting.errors[:identity_verification_settings]).to include(/is less than: 1/)
    end

    it 'keeps zeros so they fail validation', :aggregate_failures do
      setting.sms_cost_restricted_dial_codes_raw = '0, 1, 92'

      expect(setting.sms_cost_restricted_dial_codes).to match_array([0, 1, 92])
      expect(setting).not_to be_valid
      expect(setting.errors[:identity_verification_settings]).to include(/is less than: 1/)
    end
  end

  describe 'sms_cost_restricted_dial_codes validation', feature_category: :instance_resiliency do
    it 'accepts codes within the range international_dial_code allows' do
      setting.sms_cost_restricted_dial_codes = [1, 92, 999]

      expect(setting).to be_valid
    end

    it 'rejects codes above the range', :aggregate_failures do
      setting.sms_cost_restricted_dial_codes = [92, 1000]

      expect(setting).not_to be_valid
      expect(setting.errors[:identity_verification_settings]).to include(/is greater than: 999/)
    end

    it 'rejects negative codes' do
      setting.sms_cost_restricted_dial_codes = [-44]

      expect(setting).not_to be_valid
    end

    it 'accepts an empty list' do
      setting.sms_cost_restricted_dial_codes = []

      expect(setting).to be_valid
    end

    it 'rejects a null code', :aggregate_failures do
      setting.sms_cost_restricted_dial_codes = [92, nil]

      expect(setting).not_to be_valid
      expect(setting.errors[:identity_verification_settings]).to include(/is not an integer/)
    end

    it 'accepts an identity_verification_settings hash that omits the codes', :aggregate_failures do
      setting.identity_verification_settings = { unverified_account_group_creation_limit: 2 }

      expect(setting.sms_cost_restricted_dial_codes).to be_nil
      expect(setting).to be_valid
    end
  end

  describe 'security_and_compliance_settings JSON schema validation',
    feature_category: :software_composition_analysis do
    context 'with valid vac_project_ids' do
      it 'accepts an array of integers' do
        setting.security_and_compliance_settings = { 'vac_project_ids' => [1, 2, 3] }
        expect(setting).to be_valid
      end

      it 'accepts an empty array' do
        setting.security_and_compliance_settings = { 'vac_project_ids' => [] }
        expect(setting).to be_valid
      end
    end

    context 'with invalid vac_project_ids' do
      it 'rejects an array of strings' do
        setting.security_and_compliance_settings = { 'vac_project_ids' => %w[one two] }
        expect(setting).not_to be_valid
        expect(setting.errors[:security_and_compliance_settings]).to include(/is not an integer/)
      end

      it 'rejects a string value' do
        setting.security_and_compliance_settings = { 'vac_project_ids' => '1, 2, 3' }
        expect(setting).not_to be_valid
        expect(setting.errors[:security_and_compliance_settings]).to include(/is not an array/)
      end

      it 'rejects unknown properties due to additionalProperties: false' do
        setting.security_and_compliance_settings = { 'unknown_field' => true }
        expect(setting).not_to be_valid
        expect(setting.errors[:security_and_compliance_settings]).to include(/is a disallowed additional property/)
      end
    end
  end

  describe '#default_security_tracked_context_quota', feature_category: :vulnerability_management do
    it 'has a default of 2' do
      expect(setting.default_security_tracked_context_quota).to eq(2)
    end

    context 'when validating' do
      it 'allows nil' do
        setting.default_security_tracked_context_quota = nil
        expect(setting).to be_valid
      end

      it 'allows positive integers' do
        setting.default_security_tracked_context_quota = 10
        expect(setting).to be_valid
      end

      it 'does not allow 0' do
        setting.default_security_tracked_context_quota = 0
        expect(setting).not_to be_valid
        expect(setting.errors[:default_security_tracked_context_quota]).to be_present
      end

      it 'does not allow negative numbers' do
        setting.default_security_tracked_context_quota = -1
        expect(setting).not_to be_valid
      end

      it 'does not allow non-integers' do
        setting.default_security_tracked_context_quota = 1.5
        expect(setting).not_to be_valid
      end
    end
  end

  describe '#allow_instance_built_in_project_templates?', feature_category: :source_code_management do
    using RSpec::Parameterized::TableSyntax

    subject(:allow_built_in) { setting.allow_instance_built_in_project_templates? }

    where(:available, :templates_enabled, :expected) do
      true  | true  | true
      true  | false | false
      false | false | true
      false | true  | true
    end

    with_them do
      before do
        allow(setting).to receive(:instance_built_in_project_templates_enabled_available?)
          .and_return(available)
        setting.built_in_project_templates_enabled = templates_enabled
      end

      it { is_expected.to eq(expected) }
    end
  end

  describe '#ai_governance_setting_available?', feature_category: :ai_governance do
    subject { setting.ai_governance_setting_available? }

    it { is_expected.to be(true) }

    context 'when the ai_governance_settings_page feature flag is disabled' do
      before do
        stub_feature_flags(ai_governance_settings_page: false)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#block_jwt_for_reclaimed_paths' do
    def store_false(setting)
      setting.update_column(:ci_cd_settings,
        setting.ci_cd_settings.merge('block_jwt_for_reclaimed_paths' => false))
      setting.reload
    end

    context 'on GitLab.com', :saas_gitlab_com_subscriptions do
      it 'returns true even when false is stored' do
        store_false(setting)

        expect(setting.ci_cd_settings['block_jwt_for_reclaimed_paths']).to be(false)
        expect(setting.block_jwt_for_reclaimed_paths).to be(true)
      end
    end

    context 'when not on GitLab.com' do
      it 'returns the stored value' do
        store_false(setting)

        expect(setting.block_jwt_for_reclaimed_paths).to be(false)
      end
    end
  end
end
