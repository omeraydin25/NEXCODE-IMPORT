# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :settings do
  using RSpec::Parameterized::TableSyntax

  subject(:setting) { described_class.create_from_defaults }

  it_behaves_like 'sanitizable', :application_setting, %i[default_branch_name]

  it { expect(described_class).to include(CacheableAttributes) }
  it { expect(described_class).to include(ApplicationSettingImplementation) }
  it { expect(described_class.current_without_cache).to eq(described_class.last) }

  it { expect(setting).to be_valid }
  it { expect(setting.uuid).to be_present }
  it { expect(setting).to have_db_column(:auto_devops_enabled) }

  describe 'default values' do
    it 'provides the default when application settings fall back to fake settings' do
      expect(described_class.defaults[:default_remove_source_branch_after_merge]).to be(true)
      expect(described_class.defaults).to include(pages_domain_create_limit: 50, pages_domain_verify_limit: 5)
    end

    it 'has correct default values', :do_not_mock_admin_mode_setting do
      is_expected.to have_attributes(
        id: 1,
        admin_mode: false,
        ai_action_api_rate_limit: 160,
        akismet_enabled: false,
        allow_account_deletion: true,
        allow_bypass_placeholder_confirmation: false,
        allow_contribution_mapping_to_admins: false,
        allow_local_requests_from_system_hooks: true,
        allow_local_requests_from_web_hooks_and_services: false,
        allow_s3_compatible_storage_for_offline_transfer: false,
        allow_application_default_credentials_for_offline_transfer: false,
        offline_transfer_exports_enabled: false,
        offline_transfer_imports_enabled: false,
        allow_possible_spam: false,
        allow_project_creation_for_guest_and_below: true,
        allow_runner_registration_token: true,
        anonymous_searches_allowed: true,
        default_search_scope: described_class::SEARCH_SCOPE_SYSTEM_DEFAULT,
        asset_proxy_enabled: false,
        asciidoc_max_includes: 32,
        authn_data_retention_cleanup_enabled: false,
        authorized_keys_enabled: true,
        auto_accept_awarded_achievements: false,
        autocomplete_users_limit: 300,
        autocomplete_users_unauthenticated_limit: 100,
        background_operations_max_jobs: 10,
        bitbucket_server_import_limit: 6,
        bulk_import_concurrent_pipeline_batch_limit: 25,
        bulk_import_enabled: false,
        bulk_import_max_download_file_size: 5120,
        can_create_group: true,
        can_create_organization: true,
        ci_delete_pipelines_in_seconds_limit: ChronicDuration.parse('1 year'),
        ci_job_live_trace_enabled: false,
        ci_job_trace_update_interval: described_class::CI_JOB_TRACE_UPDATE_INTERVAL_DEFAULT,
        ci_job_trace_update_interval_when_being_watched:
          described_class::CI_JOB_TRACE_UPDATE_INTERVAL_WHEN_BEING_WATCHED_DEFAULT,
        ci_lint_api_require_authentication: false,
        ci_max_caches_per_job: 4,
        ci_max_includes: 150,
        ci_max_runner_managers_per_runner: 100_000,
        ci_max_total_yaml_size_bytes: 314572800,
        ci_runner_manager_cap_deletions_per_run: 1_000,
        ci_runner_manager_cap_cleanup_backlog_limit: 10_000,
        ci_runner_manager_creation_ceiling: 150_000,
        ci_stale_runner_managers_cleanup_deletions_per_run: 500,
        ci_stale_runner_managers_cleanup_backlog_limit: 5_000,
        code_suggestions_api_rate_limit: 60,
        commit_email_hostname: "users.noreply.#{Gitlab.config.gitlab.host}",
        concurrent_bitbucket_import_jobs_limit: 100,
        concurrent_bitbucket_server_import_jobs_limit: 100,
        concurrent_pull_request_import_jobs_limit: 200,
        concurrent_github_import_jobs_limit: 1000,
        concurrent_relation_batch_export_limit: 8,
        concurrent_relation_export_limit: 25,
        container_registry_cleanup_tags_service_max_list_size: 200,
        container_registry_db_enabled: false,
        container_registry_delete_tags_service_timeout: 250,
        container_registry_expiration_policies_caching: true,
        container_registry_expiration_policies_worker_capacity: 4,
        container_registry_features: [],
        container_registry_token_expire_delay: 5,
        container_registry_vendor: '',
        container_registry_version: '',
        create_organization_api_limit: 10,
        delete_merged_branches_limit: 0,
        cross_reference_checks_limit: 800,
        custom_http_clone_url_root: nil,
        decompress_archive_file_timeout: 210,
        security_update_scheduler_max_concurrency: 30,
        security_update_scheduler_project_period_in_seconds: 300,
        default_artifacts_expire_in: '30 days',
        default_branch_name: nil,
        default_branch_protection: Settings.gitlab['default_branch_protection'],
        default_branch_protection_defaults: {
          'allow_force_push' => false,
          'allowed_to_merge' => [{ 'access_level' => 40 }],
          'allowed_to_push' => [{ 'access_level' => 40 }],
          'developer_can_initial_push' => false
        },
        default_ci_config_path: nil,
        default_dark_syntax_highlighting_theme: 2,
        default_group_visibility: Settings.gitlab.default_projects_features['visibility_level'],
        default_project_creation: Settings.gitlab['default_project_creation'],
        default_project_visibility: Settings.gitlab.default_projects_features['visibility_level'],
        default_projects_limit: Settings.gitlab['default_projects_limit'],
        default_remove_source_branch_after_merge: true,
        default_snippet_visibility: Settings.gitlab.default_projects_features['visibility_level'],
        default_syntax_highlighting_theme: 1,
        deletion_adjourned_period: 30,
        deny_all_requests_except_allowed: false,
        dependency_proxy_ttl_group_policy_worker_capacity: 2,
        diagramsnet_enabled: true,
        diagramsnet_url: 'https://embed.diagrams.net',
        diff_max_commits: 1_000_000,
        diff_max_files: Commit::DEFAULT_MAX_DIFF_FILES_SETTING,
        diff_max_lines: Commit::DEFAULT_MAX_DIFF_LINES_SETTING,
        diff_max_patch_bytes: Gitlab::Git::Diff::DEFAULT_MAX_PATCH_BYTES,
        diff_max_versions: 1_000,
        disable_admin_oauth_scopes: false,
        disable_feed_token: false,
        disable_invite_members: false,
        disable_password_authentication_for_users_with_sso_identities: false,
        block_jwt_for_reclaimed_paths: true,
        disabled_oauth_sign_in_sources: [],
        dns_rebinding_protection_enabled: Settings.gitlab['dns_rebinding_protection_enabled'],
        discussions_resolve_limit: 0,
        merge_requests_rebase_limit: 30,
        draft_notes_create_limit: 0,
        notes_update_limit: 300,
        pages_domain_create_limit: 50,
        pages_domain_verify_limit: 5,
        merge_requests_read_diffs_limit: 300,
        domain_allowlist: Settings.gitlab['domain_allowlist'],
        downstream_pipeline_trigger_limit_per_project_user_sha: 0,
        environment_delete_rows_limit_per_user: 20_000,
        feature_flag_user_list_write_bytes_limit_per_user: 16.megabytes,
        job_cancel_limit_per_user_project: 150,
        job_erase_limit_per_user_project: 400,
        job_play_limit_per_user_project: 200,
        job_retry_limit_per_user_project: 320,
        pipeline_delete_limit_per_user_project: 400,
        dsa_key_restriction: 0,
        ecdsa_key_restriction: 0,
        ecdsa_sk_key_restriction: 0,
        ed25519_key_restriction: 0,
        ed25519_sk_key_restriction: 0,
        enable_language_server_restrictions: false,
        eks_integration_enabled: false,
        email_confirmation_setting: 'off',
        email_otp_enabled: false,
        email_restrictions_enabled: false,
        enforce_email_subaddress_restrictions: false,
        enforce_terms: false,
        external_authorization_service_enabled: false,
        external_pipeline_validation_service_timeout: nil,
        external_pipeline_validation_service_token: nil,
        external_pipeline_validation_service_url: nil,
        first_day_of_week: 0,
        floc_enabled: false,
        git_push_per_project_limit: 600,
        git_push_pipeline_limit: 4,
        gitaly_timeout_default: 55,
        gitaly_timeout_fast: 10,
        gitaly_timeout_medium: 30,
        gitea_import_limit: 6,
        github_gists_import_limit: 6,
        gitlab_dedicated_instance: false,
        gitlab_environment_toolkit_instance: false,
        gitlab_product_usage_data_enabled: Settings.gitlab['initial_gitlab_product_usage_data'],
        gitlab_shell_operation_limit: 600,
        gitlab_shell_operation_per_actor_limit: 6000,
        global_search_block_anonymous_searches_enabled: false,
        global_search_groups_enabled: true,
        global_search_work_items_enabled: true,
        global_search_merge_requests_enabled: true,
        global_search_snippet_titles_enabled: true,
        global_search_users_enabled: true,
        glql_db_seconds_per_ip_limit: 0,
        glql_db_seconds_per_query_limit: 0,
        glql_db_seconds_per_user_limit: 0,
        glql_duo_db_seconds_per_user_limit: 0,
        gravatar_enabled: Settings.gravatar['enabled'],
        group_api_limit: 400,
        group_archive_unarchive_api_limit: 60,
        group_create_limit: 200,
        group_download_export_limit: 1,
        group_export_limit: 6,
        group_import_limit: 6,
        group_invited_groups_api_limit: 60,
        group_projects_api_limit: 600,
        group_relations_export_download_limit: 100,
        group_relations_export_limit: 6,
        group_shared_groups_api_limit: 60,
        groups_api_limit: 200,
        help_page_documentation_base_url: 'https://docs.gitlab.com',
        help_page_hide_commercial_content: false,
        help_page_text: nil,
        helm_max_packages_count: 1000,
        hide_third_party_offers: false,
        housekeeping_enabled: true,
        housekeeping_full_repack_period: 50,
        housekeeping_gc_period: 200,
        housekeeping_incremental_repack_period: 10,
        import_sources: Settings.gitlab['import_sources'],
        inactive_resource_access_tokens_delete_after_days: 30,
        include_optional_metrics_in_service_ping: Settings.gitlab['usage_ping_enabled'],
        instance_token_prefix: '',
        invitation_flow_enforcement: false,
        invisible_captcha_enabled: false,
        issuable_csv_import_limit: 20,
        issues_create_limit: 300,
        work_item_move_limit: 100,
        jira_connect_public_key_storage_enabled: false,
        kroki_formats: { 'blockdiag' => false, 'bpmn' => false, 'excalidraw' => false, 'mermaid' => false },
        kroki_diagram_proxy_enabled: false,
        label_delete_limit: 500,
        local_markdown_version: 0,
        lock_maven_package_requests_forwarding: false,
        lock_npm_package_requests_forwarding: false,
        lock_pypi_package_requests_forwarding: false,
        lock_rubygems_package_requests_forwarding: false,
        lock_require_sha_for_merge: false,
        lock_resource_access_token_notify_inherited: false,
        login_recaptcha_protection_enabled: false,
        logging_field_schema_version: 0,
        logging_field_dual_emit_target: nil,
        math_rendering_limits_enabled: true,
        maven_package_requests_forwarding: true,
        max_artifacts_content_include_size: 5.megabytes,
        max_artifacts_size: Settings.artifacts['max_size'],
        max_attachment_size: Settings.gitlab['max_attachment_size'],
        max_decompressed_archive_size: 25600,
        max_export_size: 0,
        max_github_response_json_value_count: 250_000,
        max_github_response_size_limit: 8,
        max_import_record_size: 50,
        max_import_remote_file_size: 10240,
        max_import_size: 0,
        max_refs_per_push: 0,
        max_terraform_state_size_bytes: 0,
        max_yaml_depth: 100,
        max_yaml_size_bytes: 2.megabytes,
        markdown_upload_limit_megabytes_per_day: 10_240,
        members_delete_limit: 60,
        merge_requests_create_limit: 0,
        merge_requests_merge_ref_limit: 0,
        merge_requests_update_limit: 600,
        merge_request_closes_issues_request_limit: 2_500,
        merge_request_diff_download_request_limit: 120,
        merge_request_notes_index_unauthenticated_limit: 60,
        milestone_destroy_limit: 10,
        minimum_language_server_version: '0.1.0',
        minimum_password_length: ApplicationSettingImplementation::DEFAULT_MINIMUM_PASSWORD_LENGTH,
        mirror_available: true,
        ml_experiment_tracking_run_retention_days: 0,
        notes_create_limit: 300,
        notes_create_limit_allowlist: [],
        notify_on_unknown_sign_in: true,
        npm_package_requests_forwarding: true,
        nuget_skip_metadata_url_validation: false,
        o11y_provisioner_url: '',
        organization_cluster_agent_authorization_enabled: false,
        outbound_local_requests_whitelist: [],
        package_registry_allow_anyone_to_pull_option: true,
        package_registry_cleanup_policies_worker_capacity: 2,
        packages_cleanup_package_file_worker_capacity: 2,
        pages_extra_deployments_default_expiry_seconds: 86400,
        pages_unique_domain_default_enabled: true,
        password_authentication_enabled_for_git: true,
        password_authentication_enabled_for_web: Settings.gitlab['signin_enabled'],
        personal_access_token_prefix: 'glpat-',
        pages_deployments_api_limit: 2000,
        pg_ash_sample_interval_seconds: 1,
        pg_ash_sampling_enabled: false,
        pipeline_cancel_limit_per_user_project: 120,
        pipeline_retry_limit_per_user_project: 200,
        runner_job_list_completed_statuses_limit_per_user: 330,
        runner_job_list_project_filtered_limit_per_user: 330,
        runner_manager_list_limit_per_user: 300_000,
        pipeline_schedule_management_limit_per_user: 300,
        pipeline_trigger_management_limit_per_user: 300,
        plantuml_enabled: false,
        plantuml_diagram_proxy_enabled: false,
        project_api_limit: 400,
        project_create_limit: 200,
        project_members_api_limit: 200,
        project_download_export_limit: 1,
        project_export_enabled: true,
        project_export_limit: 6,
        project_export_limit_per_root_namespace: 0,
        project_import_limit: 6,
        project_invited_groups_api_limit: 60,
        project_jobs_api_rate_limit: 600,
        project_relations_export_download_limit: 100,
        project_relations_export_limit: 6,
        project_repositories_archive_limit: 200,
        project_repositories_archive_unauthenticated_limit: 100,
        project_repositories_blame_limit: 400,
        project_repositories_blame_unauthenticated_limit: 400,
        project_repositories_blobs_batch_limit: 5,
        project_repository_commits_api_limit: 5000,
        project_repositories_compare_limit: 0,
        project_repositories_compare_unauthenticated_limit: 0,
        projects_api_limit: 2000,
        projects_api_rate_limit_unauthenticated: 400,
        protected_branch_write_limit: 5000,
        protected_ci_variables: true,
        protected_paths: ApplicationSettingImplementation::DEFAULT_PROTECTED_PATHS,
        protected_paths_for_get_request: ApplicationSettingImplementation::DEFAULT_PROTECTED_PATHS_FOR_GET_REQUEST,
        push_event_activities_limit: 3,
        push_event_hooks_limit: 3,
        pypi_package_requests_forwarding: true,
        rubygems_package_requests_forwarding: false,
        raw_blob_request_limit: 300,
        raw_blob_request_limit_unauthenticated: ApplicationSetting::DEFAULT_RAW_BLOB_UNAUTHENTICATED_REQUEST_LIMIT,
        rate_limiting_response_text: nil,
        recaptcha_enabled: false,
        reindexing_minimum_index_size: 1.gigabyte,
        reindexing_minimum_relative_bloat_size: 0.2,
        relation_export_batch_size: 50,
        release_evidence_collections_limit_per_user: 10,
        release_evidence_max_size_bytes: 2.megabytes,
        release_writes_limit_per_project: 300,
        release_writes_limit_per_user: 600,
        remember_me_enabled: true,
        repository_checks_enabled: true,
        repository_storages_weighted: { 'default' => 100 },
        require_admin_approval_after_user_signup: true,
        require_admin_two_factor_authentication: false,
        require_email_verification_on_account_locked: false,
        delay_user_account_self_deletion: false,
        require_personal_access_token_expiry: true,
        require_sha_for_merge: false,
        require_two_factor_authentication: false,
        resource_access_token_notify_inherited: false,
        resource_usage_limits: {},
        restricted_visibility_levels: Settings.gitlab['restricted_visibility_levels'],
        root_moved_permanently_redirection: false,
        rsa_key_restriction: 0,
        runner_jobs_request_api_limit: 2000,
        runner_jobs_patch_trace_api_limit: 200,
        runner_jobs_endpoints_api_limit: 200,
        runner_manager_creation_limit: 1000,
        search_rate_limit: 30,
        search_rate_limit_allowlist: [],
        search_rate_limit_unauthenticated: 10,
        security_approval_policies_limit: 5,
        session_expire_delay: Settings.gitlab['session_expire_delay'],
        session_expire_from_init: false,
        require_minimum_email_based_otp_for_users_with_passwords: false,
        shared_runners_enabled: Settings.gitlab_ci['shared_runners_enabled'],
        shared_runners_text: nil,
        show_migrate_from_jenkins_banner: true,
        sidekiq_job_limiter_compression_threshold_bytes:
        Gitlab::SidekiqMiddleware::SizeLimiter::Validator::DEFAULT_COMPRESSION_THRESHOLD_BYTES,
        sidekiq_job_limiter_limit_bytes: Gitlab::SidekiqMiddleware::SizeLimiter::Validator::DEFAULT_SIZE_LIMIT,
        sidekiq_job_limiter_mode: Gitlab::SidekiqMiddleware::SizeLimiter::Validator::COMPRESS_MODE,
        sidekiq_timezone_override: nil,
        sign_in_restrictions: {
          'disable_password_authentication_for_users_with_sso_identities' => false,
          'root_moved_permanently_redirection' => false,
          'session_expire_from_init' => false,
          'require_minimum_email_based_otp_for_users_with_passwords' => false,
          'email_otp_enabled' => false
        },
        signup_enabled: Settings.gitlab['signup_enabled'],
        silent_admin_exports_enabled: false,
        silent_mode_enabled: false,
        snippet_size_limit: 50.megabytes,
        sourcegraph_enabled: false,
        sourcegraph_public_only: true,
        spam_check_endpoint_enabled: false,
        tags_create_limit: 100,
        terminal_max_session_time: 0,
        throttle_authenticated_git_http_enabled: false,
        throttle_authenticated_git_http_requests_per_period:
          ApplicationSetting::DEFAULT_AUTHENTICATED_GIT_HTTP_LIMIT,
        throttle_authenticated_git_http_period_in_seconds:
          ApplicationSetting::DEFAULT_AUTHENTICATED_GIT_HTTP_PERIOD,
        throttle_authenticated_dependency_proxy_enabled: false,
        throttle_authenticated_dependency_proxy_requests_per_period:
          ApplicationSetting::DEFAULT_AUTHENTICATED_DEPENDENCY_PROXY_LIMIT,
        throttle_authenticated_dependency_proxy_period_in_seconds:
          ApplicationSetting::DEFAULT_AUTHENTICATED_DEPENDENCY_PROXY_PERIOD,
        throttle_authenticated_mcp_enabled: false,
        throttle_authenticated_mcp_requests_per_period: 600,
        throttle_authenticated_mcp_period_in_seconds: 60,
        throttle_unauthenticated_git_http_enabled: false,
        throttle_unauthenticated_git_http_period_in_seconds: 3600,
        throttle_unauthenticated_git_http_requests_per_period: 3600,
        time_tracking_limit_to_hours: false,
        todos_list_api_limit: 300,
        top_level_group_creation_enabled: true,
        two_factor_grace_period: 48,
        unique_ips_limit_enabled: false,
        unique_ips_limit_per_user: 10,
        unique_ips_limit_time_window: 3600,
        usage_ping_enabled: Settings.gitlab['usage_ping_enabled'],
        usage_ping_generation_enabled: true,
        usage_ping_features_enabled: false,
        use_clickhouse_for_analytics: false,
        user_contributed_projects_api_limit: 100,
        user_deactivation_emails_enabled: true,
        user_default_external: false,
        user_default_internal_regex: nil,
        user_defaults_to_private_profile: false,
        user_projects_api_limit: 300,
        user_show_add_ssh_key_message: true,
        user_starred_projects_api_limit: 100,
        users_api_limit_followers: 100,
        users_api_limit_following: 100,
        users_api_limit_gpg_key: 120,
        users_api_limit_gpg_keys: 120,
        users_api_limit_ssh_key: 120,
        users_api_limit_ssh_keys: 120,
        users_api_limit_status: 240,
        users_get_by_id_limit: 300,
        users_get_by_id_limit_allowlist: [],
        work_item_hierarchy_add_children_limit: 300,
        work_item_update_limit: 1200,
        track_namespace_visits_limit: 60,
        valid_runner_registrars: ApplicationSettingImplementation::VALID_RUNNER_REGISTRAR_TYPES,
        vscode_extension_marketplace: {
          'enabled' => false,
          'extension_host_domain' => ::WebIde::ExtensionMarketplace::DEFAULT_EXTENSION_HOST_DOMAIN,
          'single_origin_fallback_enabled' => true
        },
        vscode_extension_marketplace_enabled?: false,
        vscode_extension_marketplace_extension_host_domain:
          ::WebIde::ExtensionMarketplace::DEFAULT_EXTENSION_HOST_DOMAIN,
        vscode_extension_marketplace_single_origin_fallback_enabled: true,
        group_hooks_create_limit: 10,
        project_hooks_create_limit: 5,
        system_hooks_create_limit: 5,
        web_hook_event_resend_limit: 5,
        web_hook_test_limit: 5,
        wiki_read_request_limit_unauthenticated: 500,
        merge_request_diffs_page_request_limit: 120,
        ipv6_rate_limit_prefix_length: Gitlab::RateLimit::IpBucket::DEFAULT_IPV6_PREFIX_LENGTH,
        merge_request_diff_resources_request_limit: 360,
        graphql_participant_fields_request_limit: 100,
        participant_walk_seconds_limit: 120,
        whats_new_variant: 'all_tiers', # changed from 0 to "all_tiers" due to enum conversion
        wiki_asciidoc_allow_uri_includes: false,
        wiki_page_max_content_bytes: 5.megabytes,
        pipeline_limit_per_user: 0,
        oauth_access_token_expires_in: ApplicationSetting::DEFAULT_OAUTH_ACCESS_TOKEN_EXPIRES_IN,
        dynamic_client_registration_enabled: true
      )
    end
  end

  describe 'USERS_UNCONFIRMED_SECONDARY_EMAILS_DELETE_AFTER_DAYS' do
    subject { described_class::USERS_UNCONFIRMED_SECONDARY_EMAILS_DELETE_AFTER_DAYS }

    it { is_expected.to eq(3) }
  end

  describe 'callbacks' do
    describe 'before_save :ensure_runners_registration_token' do
      it 'populates #runners_registration_token before save' do
        application_setting = build(:application_setting)

        # Don't use reader method as it lazily populates the token.
        # See the tests for #runners_registration_token below.
        expect(application_setting.attributes['runners_registration_token_encrypted']).to be_nil

        application_setting.save!

        expect(application_setting.attributes['runners_registration_token_encrypted']).to be_present
      end
    end

    describe 'before_save :ensure_health_check_access_token' do
      it 'populates #runners_registration_token before save' do
        application_setting = build(:application_setting)

        # Don't use reader method as it lazily populates the token.
        # See the tests for #health_check_access_token below.
        expect(application_setting.attributes['health_check_access_token']).to be_nil

        application_setting.save!

        expect(application_setting.attributes['health_check_access_token']).to be_present
      end
    end

    describe 'before_save :ensure_error_tracking_access_token' do
      it 'populates #runners_registration_token before save' do
        application_setting = build(:application_setting)

        # Don't use reader method as it lazily populates the token.
        # See the tests for #error_tracking_access_token below.
        expect(application_setting.attributes['error_tracking_access_token_encrypted']).to be_nil

        application_setting.save!

        expect(application_setting.attributes['error_tracking_access_token_encrypted']).to be_present
      end
    end
  end

  describe 'snowplow_and_product_usage_data_are_mutually_exclusive validation' do
    context 'when both snowplow and product usage data tracking are enabled' do
      before do
        setting.snowplow_enabled = true
        setting.gitlab_product_usage_data_enabled = true
      end

      it 'is invalid' do
        expect(setting).to be_invalid
        expect(setting.errors[:base]).to include(
          /Snowplow tracking and Product event tracking cannot be enabled at the same time/
        )
      end
    end

    context 'when only snowplow tracking is enabled' do
      before do
        setting.snowplow_enabled = true
        setting.gitlab_product_usage_data_enabled = false
      end

      it 'is valid' do
        expect(setting).to be_valid
      end
    end

    context 'when only product usage data tracking is enabled' do
      before do
        setting.snowplow_enabled = false
        setting.gitlab_product_usage_data_enabled = true
      end

      it 'is valid' do
        expect(setting).to be_valid
      end
    end

    context 'when neither snowplow nor product usage data tracking is enabled' do
      before do
        setting.snowplow_enabled = false
        setting.gitlab_product_usage_data_enabled = false
      end

      it 'is valid' do
        expect(setting).to be_valid
      end
    end

    context 'when changing snowplow_enabled' do
      before do
        setting.gitlab_product_usage_data_enabled = true
      end

      it 'is invalid when enabling snowplow while product usage data is enabled' do
        setting.snowplow_enabled = true

        expect(setting).to be_invalid
        expect(setting.errors[:base]).to include(
          /Snowplow tracking and Product event tracking cannot be enabled at the same time/
        )
      end
    end

    context 'when changing gitlab_product_usage_data_enabled' do
      before do
        setting.snowplow_enabled = true
      end

      it 'is invalid when enabling product usage data while snowplow is enabled' do
        setting.gitlab_product_usage_data_enabled = true

        expect(setting).to be_invalid
        expect(setting.errors[:base]).to include(
          /Snowplow tracking and Product event tracking cannot be enabled at the same time/
        )
      end
    end

    context 'when changing an unrelated attribute' do
      before do
        setting.snowplow_enabled = true
        setting.gitlab_product_usage_data_enabled = true
        setting.save!(validate: false)
      end

      it 'skips the validation and allows saving' do
        setting.home_page_url = 'https://example.com'

        expect(setting.save).to be true
        expect(setting.reload.home_page_url).to eq('https://example.com')
      end
    end
  end

  describe '#runners_registration_token' do
    context 'when allowed by application setting' do
      before do
        stub_application_setting(allow_runner_registration_token: true)
      end

      it 'is lazily populated and persists the record' do
        application_setting = build(:application_setting)

        expect(application_setting.runners_registration_token).to be_present
        expect(application_setting).to be_persisted
      end
    end

    context 'when disallowed by application setting' do
      before do
        stub_application_setting(allow_runner_registration_token: false)
      end

      it 'is not lazily populated' do
        expect(build(:application_setting).runners_registration_token).to be_nil
      end
    end
  end

  describe '#health_check_access_token' do
    it 'is lazily populated and persists the record' do
      application_setting = build(:application_setting)

      expect(application_setting.health_check_access_token).to be_present
      expect(application_setting).to be_persisted
    end

    context 'with a routable token' do
      include ::TokenAuthenticatableMatchers
      include_context 'with token authenticatable routable token context'

      subject(:token) { build(:application_setting).health_check_access_token }

      it 'includes the cell ID in the routing payload' do
        expect(token).to eq(generate_routable_token('c:1', random_bytes: random_bytes))
        expect(decoded_routing_payload(token)).to eq('c:1')
      end

      context 'when the cell ID is not set' do
        before do
          stub_config_cell({ enabled: false, id: nil })
        end

        it 'generates a routable token with an empty routing payload' do
          expect(token).to eq(generate_routable_token('', random_bytes: random_bytes))
        end
      end
    end
  end

  describe '#error_tracking_access_token' do
    it 'is lazily populated and persists the record' do
      application_setting = build(:application_setting)

      expect(application_setting.error_tracking_access_token).to be_present
      expect(application_setting).to be_persisted
    end
  end

  describe '.create_from_defaults' do
    let(:rollout_flag) { :"markdown_cache_stochastic_rollout_#{Gitlab::MarkdownCache::CACHE_COMMONMARK_VERSION}" }

    before do
      stub_const('Gitlab::MarkdownCache::CACHE_COMMONMARK_VERSION_PREVIOUS_SHIFTED',
        (Gitlab::MarkdownCache::CACHE_COMMONMARK_VERSION - 1) << 16)
      allow(Feature).to receive(:enabled?).and_call_original
    end

    it 'renders the Markdown cache without checking the cache rollout flag' do
      expect(Feature).not_to receive(:enabled?).with(rollout_flag, any_args)

      setting = described_class.create_from_defaults

      expect(setting.reload).to have_attributes(
        cached_markdown_version: setting.cached_markdown_version_for_write,
        help_page_text_html: '',
        shared_runners_text_html: '',
        after_sign_up_text_html: ''
      )
      expect(setting.skip_markdown_cache_validation?).to be(false)
    end
  end

  context 'when restrict creating duplicates' do
    let!(:current_settings) { described_class.create_from_defaults }

    it 'returns the current settings' do
      expect(described_class.create_from_defaults).to eq(current_settings)
    end
  end

  context 'when ApplicationSettings does not have a primary key' do
    before do
      allow(described_class.connection).to receive(:primary_key).with(described_class.table_name).and_return(nil)
    end

    it 'raises an exception' do
      expect { described_class.create_from_defaults }.to raise_error(/table is missing a primary key constraint/)
    end
  end

  describe 'repository read rate_limits settings' do
    it 'is accepted by the rate_limits json schema at its defaults' do
      expect(described_class.build_from_defaults).to be_valid
    end

    where(:attribute) do
      %i[
        repository_read_request_limit
        repository_read_request_limit_unauthenticated
        repository_read_request_limit_unauthenticated_per_namespace
      ]
    end

    with_them do
      it 'persists and round-trips a positive integer', :aggregate_failures do
        setting.update!(attribute => 600)

        expect(setting.reload.public_send(attribute)).to eq(600)
      end

      it 'persists and round-trips 0', :aggregate_failures do
        setting.update!(attribute => 0)

        expect(setting.reload.public_send(attribute)).to eq(0)
      end
    end
  end

  describe 'ADDRESSABLE_URL_VALIDATION_OPTIONS' do
    it 'is applied to all addressable_url validated properties' do
      url_validators = described_class.validators.select { |validator| validator.is_a?(AddressableUrlValidator) }

      url_validators.each do |validator|
        expect(validator.options).to match(hash_including(described_class::ADDRESSABLE_URL_VALIDATION_OPTIONS)),
          "#{validator.attributes} should use ADDRESSABLE_URL_VALIDATION_OPTIONS"
      end
    end
  end

  describe '#disabled_oauth_sign_in_sources=' do
    before do
      allow(Devise).to receive(:omniauth_providers).and_return([:github])
    end

    it 'removes unknown sources (as strings) from the array' do
      setting.disabled_oauth_sign_in_sources = %w[github test]

      expect(setting).to be_valid
      expect(setting.disabled_oauth_sign_in_sources).to eq ['github']
    end

    it 'removes unknown sources (as symbols) from the array' do
      setting.disabled_oauth_sign_in_sources = %i[github test]

      expect(setting).to be_valid
      expect(setting.disabled_oauth_sign_in_sources).to eq ['github']
    end

    it 'ignores nil' do
      setting.disabled_oauth_sign_in_sources = nil

      expect(setting).to be_valid
      expect(setting.disabled_oauth_sign_in_sources).to be_empty
    end
  end

  describe 'performance bar settings' do
    describe 'performance_bar_allowed_group' do
      context 'with no performance_bar_allowed_group_id saved' do
        it 'returns nil' do
          expect(setting.performance_bar_allowed_group).to be_nil
        end
      end

      context 'with a performance_bar_allowed_group_id saved' do
        let(:group) { create(:group) }

        before do
          setting.update!(performance_bar_allowed_group_id: group.id)
        end

        it 'returns the group' do
          expect(setting.reload.performance_bar_allowed_group).to eq(group)
        end
      end
    end

    describe 'performance_bar_enabled' do
      context 'with the Performance Bar is enabled' do
        let(:group) { create(:group) }

        before do
          setting.update!(performance_bar_allowed_group_id: group.id)
        end

        it 'returns true' do
          expect(setting.reload.performance_bar_enabled).to be_truthy
        end
      end
    end
  end

  describe '#project_defaults' do
    context 'for json schema validation' do
      it 'allows only known keys', :aggregate_failures do
        is_expected.to allow_value({}).for(:project_defaults)
        is_expected.to allow_value({ 'default_remove_source_branch_after_merge' => false }).for(:project_defaults)
        is_expected.not_to allow_value({ 'foo' => 'bar' }).for(:project_defaults)
      end
    end
  end

  describe '#ml_settings' do
    it 'allows only known keys and a retention period from 0 to 36500 days', :aggregate_failures do
      is_expected.to allow_value({}).for(:ml_settings)
      is_expected.to allow_value({ 'ml_experiment_tracking_run_retention_days' => 36_500 }).for(:ml_settings)
      is_expected.not_to allow_value({ 'ml_experiment_tracking_run_retention_days' => -1 }).for(:ml_settings)
      is_expected.not_to allow_value({ 'ml_experiment_tracking_run_retention_days' => 36_501 }).for(:ml_settings)
      is_expected.not_to allow_value({ 'foo' => 'bar' }).for(:ml_settings)
    end

    it 'validates the retention period', :aggregate_failures do
      is_expected.to validate_numericality_of(:ml_experiment_tracking_run_retention_days)
        .only_integer
        .is_greater_than_or_equal_to(0)
        .is_less_than_or_equal_to(36_500)
      is_expected.not_to allow_value(nil).for(:ml_experiment_tracking_run_retention_days)
    end
  end

  describe '#ml_experiment_tracking_run_retention_enabled_at' do
    let(:start_time) { Time.zone.parse('2026-11-13 10:00:00') }

    def update_retention_days(days)
      setting.update!(ml_experiment_tracking_run_retention_days: days)
      setting.reload.ml_experiment_tracking_run_retention_enabled_at
    end

    it 'is set when the period changes from 0 to a positive value' do
      travel_to(start_time) do
        expect(update_retention_days(730)).to eq(start_time)
      end
    end

    context 'when retention is on' do
      before do
        travel_to(start_time) { update_retention_days(730) }
      end

      it 'is kept when the period is lengthened' do
        travel_to(start_time + 1.day) do
          expect(update_retention_days(1000)).to eq(start_time)
        end
      end

      it 'is kept when the period is shortened' do
        travel_to(start_time + 1.day) do
          expect(update_retention_days(30)).to eq(start_time)
        end
      end

      it 'is cleared when the period changes to 0' do
        expect { update_retention_days(0) }
          .to change { setting.reload.ml_experiment_tracking_run_retention_enabled_at }.from(start_time).to(nil)
      end

      it 'stays nil when the settings are saved again with the period at 0' do
        expect { update_retention_days(0) }
          .to change { setting.reload.ml_experiment_tracking_run_retention_enabled_at }.from(start_time).to(nil)

        setting.update!(default_projects_limit: 20)

        expect(update_retention_days(0)).to be_nil
      end

      it 'is set again when retention is turned off and on again' do
        update_retention_days(0)

        travel_to(start_time + 1.day) do
          expect(update_retention_days(30)).to eq(start_time + 1.day)
        end
      end
    end
  end

  describe '#ml_experiment_tracking_run_first_deletion_at' do
    let(:start_time) { Time.zone.parse('2026-11-13 10:00:00') }

    it 'is nil while retention is off' do
      expect(setting.ml_experiment_tracking_run_first_deletion_at).to be_nil
    end

    context 'when retention is on' do
      before do
        travel_to(start_time) { setting.update!(ml_experiment_tracking_run_retention_days: 730) }
      end

      it 'is one period after retention was turned on' do
        expect(setting.ml_experiment_tracking_run_first_deletion_at).to eq(start_time + 730.days)
      end

      it 'ignores a period that is not saved' do
        setting.ml_experiment_tracking_run_retention_days = 30

        expect(setting.ml_experiment_tracking_run_first_deletion_at).to eq(start_time + 730.days)
      end
    end
  end

  context 'with diff limit settings' do
    describe '#diff_max_patch_bytes' do
      context 'for validations' do
        it { is_expected.to validate_presence_of(:diff_max_patch_bytes) }

        it 'validates diff_max_patch_bytes is an integer within defined bounds' do
          is_expected.to validate_numericality_of(:diff_max_patch_bytes)
          .only_integer
          .is_greater_than_or_equal_to(Gitlab::Git::Diff::DEFAULT_MAX_PATCH_BYTES)
          .is_less_than_or_equal_to(Gitlab::Git::Diff::MAX_PATCH_BYTES_UPPER_BOUND)
        end
      end
    end

    describe '#diff_max_files' do
      context 'for validations' do
        it { is_expected.to validate_presence_of(:diff_max_files) }

        it 'validates diff_max_files is an integer within allowed bounds' do
          is_expected
            .to validate_numericality_of(:diff_max_files)
            .only_integer
            .is_greater_than_or_equal_to(Commit::DEFAULT_MAX_DIFF_FILES_SETTING)
            .is_less_than_or_equal_to(Commit::MAX_DIFF_FILES_SETTING_UPPER_BOUND)
        end
      end
    end

    describe '#diff_max_lines' do
      context 'for validations' do
        it { is_expected.to validate_presence_of(:diff_max_lines) }

        it 'validates diff_max_lines is an integer within allowed bounds' do
          is_expected
            .to validate_numericality_of(:diff_max_lines)
            .only_integer
            .is_greater_than_or_equal_to(Commit::DEFAULT_MAX_DIFF_LINES_SETTING)
            .is_less_than_or_equal_to(Commit::MAX_DIFF_LINES_SETTING_UPPER_BOUND)
        end
      end
    end

    describe 'oauth_settings jsonb settings' do
      context 'for oauth_settings jsonB schema validation' do
        it { is_expected.to allow_value({}).for(:oauth_settings) }
        it { is_expected.to allow_value({ oauth_access_token_expires_in: nil }).for(:oauth_settings) }
      end

      describe '#oauth_access_token_expires_in' do
        it 'defaults to ApplicationSetting::DEFAULT_OAUTH_ACCESS_TOKEN_EXPIRES_IN' do
          expect(setting.oauth_access_token_expires_in).to eq(ApplicationSetting::DEFAULT_OAUTH_ACCESS_TOKEN_EXPIRES_IN)
        end

        it { is_expected.to allow_value(nil).for(:oauth_access_token_expires_in) }

        it "allows DEFAULT_OAUTH_ACCESS_TOKEN_EXPIRES_IN (7200)" do
          is_expected.to allow_value(
          ApplicationSetting::DEFAULT_OAUTH_ACCESS_TOKEN_EXPIRES_IN
        ).for(:oauth_access_token_expires_in)
        end

        it { is_expected.not_to allow_value(7201).for(:oauth_access_token_expires_in) }
        it { is_expected.to allow_value(7200).for(:oauth_access_token_expires_in) }
        it { is_expected.to allow_value(300).for(:oauth_access_token_expires_in) }
        it { is_expected.not_to allow_value(299).for(:oauth_access_token_expires_in) }
        it { is_expected.not_to allow_value(0).for(:oauth_access_token_expires_in) }
        it { is_expected.not_to allow_value(-1).for(:oauth_access_token_expires_in) }
      end

      describe '#dynamic_client_registration_enabled' do
        it 'defaults to true' do
          expect(setting.dynamic_client_registration_enabled).to be(true)
        end

        it { is_expected.to allow_value({ dynamic_client_registration_enabled: true }).for(:oauth_settings) }
        it { is_expected.to allow_value({ dynamic_client_registration_enabled: false }).for(:oauth_settings) }
        it { is_expected.not_to allow_value({ dynamic_client_registration_enabled: 'yes' }).for(:oauth_settings) }
      end
    end

    describe 'diff_limits jsonb settings' do
      context 'for diff_limits json schema validation' do
        it 'allows valid integer values' do
          is_expected.to allow_value({
            diff_max_patch_bytes: 300_000,
            diff_max_files: 2000,
            diff_max_lines: 60_000,
            diff_max_versions: 500,
            diff_max_commits: 100
          }).for(:diff_limits)
        end

        it 'allows empty hash' do
          is_expected.to allow_value({}).for(:diff_limits)
        end

        it 'does not allow unknown properties' do
          is_expected.not_to allow_value({ unknown_key: 1 }).for(:diff_limits)
        end

        where(:attribute) do
          %i[diff_max_patch_bytes diff_max_files diff_max_lines diff_max_versions diff_max_commits]
        end

        with_them do
          it { is_expected.not_to allow_value({ attribute => -1 }).for(:diff_limits) }
          it { is_expected.not_to allow_value({ attribute => 0 }).for(:diff_limits) }
          it { is_expected.not_to allow_value({ attribute => 'abc' }).for(:diff_limits) }
        end
      end

      it 'has correct defaults for migrated diff settings', :aggregate_failures do
        expect(setting.diff_max_patch_bytes).to eq(Gitlab::Git::Diff::DEFAULT_MAX_PATCH_BYTES)
        expect(setting.diff_max_files).to eq(Commit::DEFAULT_MAX_DIFF_FILES_SETTING)
        expect(setting.diff_max_lines).to eq(Commit::DEFAULT_MAX_DIFF_LINES_SETTING)
      end

      it 'has correct defaults for new diff settings', :aggregate_failures do
        expect(setting.diff_max_versions).to eq(1_000)
        expect(setting.diff_max_commits).to eq(1_000_000)
      end
    end

    describe 'legacy diff limit columns' do
      where(:attrs) do
        [
          { diff_limits: { diff_max_patch_bytes: 300_000, diff_max_files: 2000, diff_max_lines: 60_000,
                           diff_max_versions: 1_000, diff_max_commits: 1_000_000 } },
          { diff_max_patch_bytes: 300_000, diff_max_files: 2000, diff_max_lines: 60_000 }
        ]
      end

      with_them do
        it 'reads and writes only diff_limits', :aggregate_failures do
          described_class.where(id: setting.id).update_all(
            diff_max_patch_bytes: 1, diff_max_files: 1, diff_max_lines: 1
          )

          setting.update!(attrs)

          legacy_diff_limits = described_class.connection.select_one(<<~SQL)
            SELECT diff_max_patch_bytes, diff_max_files, diff_max_lines
            FROM application_settings
            WHERE id = #{setting.id}
          SQL

          expect(legacy_diff_limits).to include(
            'diff_max_patch_bytes' => 1,
            'diff_max_files' => 1,
            'diff_max_lines' => 1
          )
          expect(setting.reload).to have_attributes(
            diff_max_patch_bytes: 300_000,
            diff_max_files: 2000,
            diff_max_lines: 60_000
          )
        end
      end
    end

    describe 'dependency_management_settings jsonb settings' do
      context 'for dependency_management_settings json schema validation' do
        it 'allows a valid concurrency value' do
          is_expected.to allow_value({ security_update_scheduler_max_concurrency: 50 })
            .for(:dependency_management_settings)
        end

        it 'allows zero to pause scheduling' do
          is_expected.to allow_value({ security_update_scheduler_max_concurrency: 0 })
            .for(:dependency_management_settings)
        end

        it 'allows empty hash' do
          is_expected.to allow_value({}).for(:dependency_management_settings)
        end

        it 'does not allow unknown properties' do
          is_expected.not_to allow_value({ unknown_key: 1 }).for(:dependency_management_settings)
        end

        it 'does not allow negative values' do
          is_expected.not_to allow_value({ security_update_scheduler_max_concurrency: -1 })
            .for(:dependency_management_settings)
        end

        it 'does not allow non-integer values' do
          is_expected.not_to allow_value({ security_update_scheduler_max_concurrency: 'abc' })
            .for(:dependency_management_settings)
        end

        it 'allows a zero scheduler period to remove the limit' do
          is_expected.to allow_value({ security_update_scheduler_project_period_in_seconds: 0 })
            .for(:dependency_management_settings)
        end

        it 'does not allow a negative scheduler period' do
          is_expected.not_to allow_value({ security_update_scheduler_project_period_in_seconds: -1 })
            .for(:dependency_management_settings)
        end

        it 'allows a scheduler period of one day' do
          is_expected.to allow_value({ security_update_scheduler_project_period_in_seconds: 86400 })
            .for(:dependency_management_settings)
        end

        it 'does not allow a scheduler period longer than one day' do
          is_expected.not_to allow_value({ security_update_scheduler_project_period_in_seconds: 86401 })
            .for(:dependency_management_settings)
        end
      end
    end
  end

  describe '#sourcegraph_url_is_com?' do
    where(:url, :is_com) do
      'https://sourcegraph.com' | true
      'https://sourcegraph.com/' | true
      'https://www.sourcegraph.com' | true
      'shttps://www.sourcegraph.com' | false
      'https://sourcegraph.example.com/' | false
      'https://sourcegraph.org/' | false
    end

    with_them do
      it 'matches the url with sourcegraph.com' do
        setting.sourcegraph_url = url

        expect(setting.sourcegraph_url_is_com?).to eq(is_com)
      end
    end
  end

  describe '#instance_review_permitted?', :request_store, :use_clean_rails_memory_store_caching, :without_license do
    subject { setting.instance_review_permitted? }

    before do
      allow(Rails.cache).to receive(:fetch).and_call_original
    end

    where(users_over_minimum: [-1, 0, 1])

    with_them do
      it 'permits instance review when user count meets minimum requirement' do
        expect(Rails.cache).to receive(:fetch).with('limited_users_count', anything)
          .and_return(::ApplicationSetting::INSTANCE_REVIEW_MIN_USERS + users_over_minimum)
        is_expected.to be(users_over_minimum >= 0)
      end
    end
  end

  describe 'email_restrictions' do
    context 'when email restrictions are enabled' do
      before do
        setting.email_restrictions_enabled = true
      end

      it 'allows empty email restrictions' do
        setting.email_restrictions = ''

        expect(setting).to be_valid
      end

      it 'accepts valid email restrictions regex' do
        setting.email_restrictions = '\+'

        expect(setting).to be_valid
      end

      it 'does not accept invalid email restrictions regex' do
        setting.email_restrictions = '+'

        expect(setting).not_to be_valid
      end

      it 'sets an error when regex is not valid' do
        setting.email_restrictions = '+'

        expect(setting).not_to be_valid
        expect(setting.errors.messages[:email_restrictions].first)
          .to eq(_('not valid RE2 syntax: no argument for repetition operator: +'))
      end
    end

    context 'when email restrictions are disabled' do
      before do
        setting.email_restrictions_enabled = false
      end

      it 'allows empty email restrictions' do
        setting.email_restrictions = ''

        expect(setting).to be_valid
      end

      it 'invalid regex is not valid' do
        setting.email_restrictions = '+'

        expect(setting).not_to be_valid
      end
    end
  end

  it_behaves_like 'application settings examples'

  describe '#validate_logging_field_dual_emit_target' do
    context 'when logging_field_dual_emit_target is nil' do
      before do
        setting.logging_field_dual_emit_target = nil
      end

      it 'is valid' do
        expect(setting).to be_valid
      end
    end

    context 'when logging_field_dual_emit_target is greater than logging_field_schema_version' do
      before do
        setting.logging_field_schema_version = 0
        setting.logging_field_dual_emit_target = 1
      end

      it 'is valid' do
        expect(setting).to be_valid
      end
    end

    context 'when logging_field_dual_emit_target is equal to logging_field_schema_version' do
      before do
        setting.logging_field_schema_version = 1
        setting.logging_field_dual_emit_target = 1
      end

      it 'is not valid' do
        expect(setting).not_to be_valid
        expect(setting.errors.messages[:logging_field_dual_emit_target].first)
          .to eq('must be greater than logging_field_schema_version (1)')
      end
    end

    context 'when logging_field_dual_emit_target is less than logging_field_schema_version' do
      before do
        setting.logging_field_schema_version = 2
        setting.logging_field_dual_emit_target = 1
      end

      it 'is not valid' do
        expect(setting).not_to be_valid
        expect(setting.errors.messages[:logging_field_dual_emit_target].first)
          .to eq('must be greater than logging_field_schema_version (2)')
      end
    end
  end

  describe 'kroki_format_supported?' do
    it 'returns true when Excalidraw is enabled' do
      setting.kroki_formats_excalidraw = true
      expect(setting.kroki_format_supported?('excalidraw')).to be(true)
    end

    it 'returns true when BlockDiag is enabled' do
      setting.kroki_formats_blockdiag = true
      # format "blockdiag" aggregates multiple diagram types: actdiag, blockdiag, nwdiag...
      expect(setting.kroki_format_supported?('actdiag')).to be(true)
      expect(setting.kroki_format_supported?('blockdiag')).to be(true)
    end

    it 'returns false when BlockDiag is disabled' do
      setting.kroki_formats_blockdiag = false
      # format "blockdiag" aggregates multiple diagram types: actdiag, blockdiag, nwdiag...
      expect(setting.kroki_format_supported?('actdiag')).to be(false)
      expect(setting.kroki_format_supported?('blockdiag')).to be(false)
    end

    it 'returns false when the diagram type is optional and not enabled' do
      expect(setting.kroki_format_supported?('bpmn')).to be(false)
      expect(setting.kroki_format_supported?('mermaid')).to be(false)
    end

    it 'returns true when the diagram type is enabled by default' do
      expect(setting.kroki_format_supported?('vegalite')).to be(true)
      expect(setting.kroki_format_supported?('nomnoml')).to be(true)
      expect(setting.kroki_format_supported?('unknown-diagram-type')).to be(false)
    end

    it 'returns false when the diagram type is unknown' do
      expect(setting.kroki_format_supported?('unknown-diagram-type')).to be(false)
    end
  end

  describe 'kroki_formats' do
    it 'returns the value for kroki_formats' do
      setting.kroki_formats = { blockdiag: true, bpmn: false, excalidraw: true, mermaid: true }
      expect(setting.kroki_formats_blockdiag).to be(true)
      expect(setting.kroki_formats_bpmn).to be(false)
      expect(setting.kroki_formats_excalidraw).to be(true)
      expect(setting.kroki_formats_mermaid).to be(true)
    end
  end

  describe 'default_branch_protection_defaults' do
    let(:defaults) { { name: 'main', push_access_level: 30, merge_access_level: 30, unprotect_access_level: 40 } }

    it 'returns the value for default_branch_protection_defaults' do
      setting.default_branch_protection_defaults = defaults
      expect(setting.default_branch_protection_defaults['name']).to eq('main')
      expect(setting.default_branch_protection_defaults['push_access_level']).to eq(30)
      expect(setting.default_branch_protection_defaults['merge_access_level']).to eq(30)
      expect(setting.default_branch_protection_defaults['unprotect_access_level']).to eq(40)
    end

    context 'when provided with content that does not match the JSON schema' do
      # valid json
      it { is_expected.to allow_value({ name: 'bar' }).for(:default_branch_protection_defaults) }

      # invalid json
      it { is_expected.not_to allow_value({ foo: 'bar' }).for(:default_branch_protection_defaults) }
    end
  end

  describe '#editor_extensions' do
    it 'sets the correct default values' do
      expect(setting.enable_language_server_restrictions).to be(false)
      expect(setting.minimum_language_server_version).to eq('0.1.0')
    end

    context 'when provided different invalid values' do
      using RSpec::Parameterized::TableSyntax

      where(:enable_language_server_restrictions, :minimum_language_server_version) do
        false | nil
        true | 'invalid semantic version'
        true | ''
      end

      with_them do
        let(:value) do
          {
            enable_language_server_restrictions: enable_language_server_restrictions,
            minimum_language_server_version: minimum_language_server_version
          }
        end

        it { is_expected.not_to allow_value(value).for(:editor_extensions) }
      end
    end

    context 'when provided different valid values' do
      using RSpec::Parameterized::TableSyntax

      where(:enable_language_server_restrictions, :minimum_language_server_version) do
        false | '0.1.0'
        true | '8.0.0'
      end

      with_them do
        let(:value) do
          {
            enable_language_server_restrictions: enable_language_server_restrictions,
            minimum_language_server_version: minimum_language_server_version
          }
        end

        it { is_expected.to allow_value(value).for(:editor_extensions) }
      end
    end
  end

  describe '#vscode_extension_marketplace' do
    let(:invalid_custom) { { enabled: false, preset: "custom", custom_values: {} } }
    let(:invalid_custom_urls) do
      {
        enabled: true,
        preset: "custom",
        custom_values: {
          item_url: "abc",
          service_url: "def",
          resource_url_template: "ghi"
        }
      }
    end

    let(:valid_custom) do
      {
        enabled: false,
        preset: "custom",
        custom_values: {
          item_url: "https://example.com",
          service_url: "https://example.com",
          resource_url_template: "https://example.com"
        }
      }
    end

    let(:valid_open_vsx) { { enabled: true, preset: "open_vsx" } }
    let(:valid_open_vsx_with_custom) { valid_custom.merge(valid_open_vsx) }

    # valid json
    it { is_expected.to allow_value({}).for(:vscode_extension_marketplace) }
    it { is_expected.to allow_value(valid_open_vsx).for(:vscode_extension_marketplace) }
    it { is_expected.to allow_value(valid_open_vsx_with_custom).for(:vscode_extension_marketplace) }
    it { is_expected.to allow_value(valid_custom).for(:vscode_extension_marketplace) }

    # invalid json
    it { is_expected.not_to allow_value({ enabled: false, preset: "foo" }).for(:vscode_extension_marketplace) }
    it { is_expected.not_to allow_value({ enabled: true, preset: "custom" }).for(:vscode_extension_marketplace) }
    it { is_expected.not_to allow_value(invalid_custom).for(:vscode_extension_marketplace) }
    it { is_expected.not_to allow_value(invalid_custom_urls).for(:vscode_extension_marketplace) }
  end

  describe '#code_dropdown_custom_clients' do
    let(:valid_entry) do
      {
        'name' => 'VSCodium',
        'ssh_url_template' => 'vscodium://vscode.git/clone?url={url}',
        'http_url_template' => 'vscodium://vscode.git/clone?url={url}'
      }
    end

    it { is_expected.to allow_value([]).for(:code_dropdown_custom_clients) }
    it { is_expected.to allow_value([valid_entry]).for(:code_dropdown_custom_clients) }

    it 'rejects entries missing both URL templates' do
      expect(setting).not_to allow_value([{ 'name' => 'X' }]).for(:code_dropdown_custom_clients)
    end

    # A blank template is skipped by the entry validation, so without a schema minimum an entry
    # holding only a blank template would save and then render no link at all.
    it 'rejects entries whose only URL template is blank' do
      %w[ssh_url_template http_url_template].each do |key|
        expect(setting).not_to allow_value([{ 'name' => 'X', key => '' }]).for(:code_dropdown_custom_clients)
      end
    end

    it 'rejects more than 20 entries' do
      entries = Array.new(21) { |i| valid_entry.merge('name' => "C#{i}") }
      expect(setting).not_to allow_value(entries).for(:code_dropdown_custom_clients)
    end

    it 'rejects templates without {url} placeholder' do
      bad = { 'name' => 'X', 'http_url_template' => 'https://example.com/' }
      setting.code_dropdown_custom_clients = [bad]
      expect(setting).not_to be_valid
      expect(setting.errors[:code_dropdown_custom_clients].join).to include('{url}')
    end

    it 'accepts any URL scheme an admin chooses' do
      # Git clients register their own schemes and new ones keep appearing, so admins must not
      # be limited to a list GitLab ships.
      [
        'vscode://vscode.git/clone?url={url}',
        'sourcetree://cloneRepo/{url}',
        'gittower://openRepo/{url}',
        'x-github-client://openRepo/{url}',
        'futureclient://whatever/{url}'
      ].each do |template|
        client = { 'name' => "C#{template}", 'http_url_template' => template }

        expect(setting).to allow_value([client]).for(:code_dropdown_custom_clients)
      end
    end

    # #security -- an instance admin controls this value and it is rendered as a link href,
    # so a script-executing scheme here would be stored XSS for every user of the instance.
    it 'rejects every blocked URL scheme' do
      described_class::CODE_DROPDOWN_BLOCKED_SCHEMES.each do |scheme|
        setting.code_dropdown_custom_clients = [
          { 'name' => 'Evil', 'http_url_template' => "#{scheme}:payload/{url}" }
        ]

        expect(setting).not_to be_valid
        expect(setting.errors[:code_dropdown_custom_clients].join).to include('is not allowed')
      end
    end

    # #security -- these bypass the scheme check by casing or by smuggling a newline, so they
    # are listed explicitly rather than derived from the constant.
    it 'rejects blocked schemes disguised by casing or encoded characters' do
      [
        'JaVaScRiPt:alert(1)/{url}',
        'javascript://example.com%0aalert(1)?{url}',
        'DATA:text/html,<script>alert(1)</script>?{url}'
      ].each do |payload|
        setting.code_dropdown_custom_clients = [{ 'name' => 'Evil', 'http_url_template' => payload }]

        expect(setting).not_to be_valid
        expect(setting.errors[:code_dropdown_custom_clients].join).to include('is not allowed')
      end
    end

    it 'rejects templates that are not parsable URLs' do
      ['vscode://a b/clone?url={url}', "vscode://a\tb?url={url}", '{url}'].each do |payload|
        setting.code_dropdown_custom_clients = [{ 'name' => 'X', 'http_url_template' => payload }]

        expect(setting).not_to be_valid
        expect(setting.errors[:code_dropdown_custom_clients].join).to include('must be a valid URL')
      end
    end

    it 'rejects duplicate names case-insensitively and names the first entry' do
      duplicate = [
        valid_entry,
        valid_entry.merge('name' => '  vscodium  ', 'ssh_url_template' => 'tower://open/{url}',
          'http_url_template' => 'tower://open/{url}')
      ]
      setting.code_dropdown_custom_clients = duplicate

      expect(setting).not_to be_valid
      expect(setting.errors[:code_dropdown_custom_clients].join)
        .to include('entry 2', 'is already used by entry 1')
    end

    it 'rejects the same template reused by a different entry' do
      duplicate = [valid_entry, valid_entry.merge('name' => 'Other')]
      setting.code_dropdown_custom_clients = duplicate

      expect(setting).not_to be_valid
      expect(setting.errors[:code_dropdown_custom_clients].join).to include('is already used by entry 1')
    end

    it 'allows one entry to reuse its own template for SSH and HTTPS' do
      shared = 'vscodium://vscode.git/clone?url={url}'
      client = { 'name' => 'VSCodium', 'ssh_url_template' => shared, 'http_url_template' => shared }

      expect(setting).to allow_value([client]).for(:code_dropdown_custom_clients)
    end

    it 'rejects payloads over the serialized byte limit' do
      # `maxLength` in the JSON schema counts characters, so multi-byte input can satisfy the
      # schema while still blowing past the byte budget for the settings row.
      wide = valid_entry.merge('name' => '😀' * 50, 'ssh_url_template' => "vscodium://#{'😀' * 480}{url}")
      entries = Array.new(20) { |i| wide.merge('http_url_template' => "vscodium://#{i}/{url}") }
      setting.code_dropdown_custom_clients = entries

      expect(setting).not_to be_valid
      expect(setting.errors[:code_dropdown_custom_clients].join).to include('is too large. Maximum size allowed is')
    end
  end

  describe '#vscode_extension_marketplace_enabled' do
    it 'is updated when underlying vscode_extension_marketplace changes' do
      expect(setting.vscode_extension_marketplace_enabled).to be(false)

      setting.vscode_extension_marketplace = { enabled: true, preset: "open_vsx" }

      expect(setting.vscode_extension_marketplace_enabled).to be(true)
    end

    it 'updates the underlying vscode_extension_marketplace when changed' do
      setting.vscode_extension_marketplace = { enabled: true, preset: "open_vsx" }

      setting.vscode_extension_marketplace_enabled = false

      expect(setting.vscode_extension_marketplace).to eq({ "enabled" => false, "preset" => "open_vsx" })
    end
  end

  describe '#vscode_extension_marketplace_extension_host_domain' do
    context 'with valid domain' do
      it { is_expected.to allow_value({ extension_host_domain: 'foo.net' }).for(:vscode_extension_marketplace) }
      it { is_expected.to allow_value({ extension_host_domain: 'cdn.foo.net' }).for(:vscode_extension_marketplace) }
    end

    context "with invalid domain" do
      using RSpec::Parameterized::TableSyntax

      where(:domain) do
        %w[
          foo
          invalid domain
          http://foo.com
          example..com
          -example.com
          example.com-
          .example.com
          example.com.
        ]
      end

      with_them do
        it { is_expected.not_to allow_value({ extension_host_domain: domain }).for(:vscode_extension_marketplace) }
      end
    end
  end

  describe '#vscode_extension_marketplace_single_origin_fallback_enabled' do
    it 'is updated when underlying vscode_extension_marketplace changes' do
      expect(setting.vscode_extension_marketplace_single_origin_fallback_enabled).to be(true)

      setting.vscode_extension_marketplace = { single_origin_fallback_enabled: false }

      expect(setting.vscode_extension_marketplace_single_origin_fallback_enabled).to be(false)
    end

    it 'updates the underlying vscode_extension_marketplace when changed' do
      setting.vscode_extension_marketplace = { single_origin_fallback_enabled: true }

      setting.vscode_extension_marketplace_single_origin_fallback_enabled = false

      expect(setting.vscode_extension_marketplace).to eq({ "single_origin_fallback_enabled" => false })
    end
  end

  describe '#static_objects_external_storage_auth_token=', :aggregate_failures do
    subject(:set_auth_token) { setting.static_objects_external_storage_auth_token = token }

    let(:token) { 'Test' }

    it 'stores an encrypted version of the token' do
      set_auth_token

      expect(setting[:static_objects_external_storage_auth_token]).to be_nil
      expect(setting[:static_objects_external_storage_auth_token_encrypted]).to be_present
      expect(setting.static_objects_external_storage_auth_token).to eq('Test')
    end

    context 'when token is empty' do
      let(:token) { '' }

      it 'removes an encrypted version of the token' do
        set_auth_token

        expect(setting[:static_objects_external_storage_auth_token]).to be_nil
        expect(setting[:static_objects_external_storage_auth_token_encrypted]).to be_nil
        expect(setting.static_objects_external_storage_auth_token).to be_nil
      end
    end

    context 'with plaintext token only' do
      let(:plaintext_token) { Devise.friendly_token(20) }

      it 'encrypts the plaintext token' do
        set_auth_token

        described_class.update!(static_objects_external_storage_auth_token: plaintext_token)

        setting.reload
        expect(setting[:static_objects_external_storage_auth_token]).to be_nil
        expect(setting[:static_objects_external_storage_auth_token_encrypted]).not_to be_nil
        expect(setting.static_objects_external_storage_auth_token).to eq(plaintext_token)
      end
    end
  end

  describe '#database_grafana_api_key' do
    it 'is encrypted' do
      setting.database_grafana_api_key = 'somesecret'

      aggregate_failures do
        expect(setting.encrypted_database_grafana_api_key).to be_present
        expect(setting.encrypted_database_grafana_api_key_iv).to be_present
        expect(setting.encrypted_database_grafana_api_key).not_to eq(setting.database_grafana_api_key)
      end
    end
  end

  context "when inactive project deletion" do
    it "validates warning email after months is less than delete after months" do
      setting[:inactive_projects_delete_after_months] = 3
      setting[:inactive_projects_send_warning_email_after_months] = 6

      expect(setting).to be_invalid
    end

    it 'validates inactive project warning email period is greater than zero' do
      is_expected.to validate_numericality_of(:inactive_projects_send_warning_email_after_months).is_greater_than(0)
    end

    it { is_expected.to validate_numericality_of(:inactive_projects_delete_after_months).is_greater_than(0) }

    it "deletes the redis key used for tracking inactive projects deletion warning emails when setting is updated",
      :clean_gitlab_redis_shared_state do
      Gitlab::Redis::SharedState.with do |redis|
        redis.hset("inactive_projects_deletion_warning_email_notified", "project:1", "2020-01-01")
      end

      Gitlab::Redis::SharedState.with do |redis|
        expect { setting.update!(inactive_projects_delete_after_months: 6) }
          .to change { redis.hgetall('inactive_projects_deletion_warning_email_notified') }.to({})
      end
    end
  end

  context 'with personal accesss token prefix' do
    it 'sets the correct default value' do
      expect(setting.personal_access_token_prefix).to eql('glpat-')
    end
  end

  context 'with instance token prefix' do
    it 'defaults to an empty string' do
      expect(setting.instance_token_prefix).to eq('')
    end

    it { is_expected.to allow_value('', 'acme', 'STAGING').for(:instance_token_prefix) }
    it { is_expected.not_to allow_value('gl').for(:instance_token_prefix) }
    it { is_expected.not_to allow_value('has-hyphen').for(:instance_token_prefix) }
    it { is_expected.not_to allow_value('a' * 21).for(:instance_token_prefix) }

    it 'does not block saving other settings while the legacy "gl" value is still persisted' do
      setting.save!(validate: false) if setting.new_record?
      setting.update_column(:token_prefixes, setting.token_prefixes.merge('instance_token_prefix' => 'gl'))
      setting.reload

      expect(setting.instance_token_prefix).to eq('gl')
      expect { setting.update!(home_page_url: 'https://example.com') }.not_to raise_error
    end

    it 'allows changing away from a persisted legacy "gl" value' do
      setting.save!(validate: false) if setting.new_record?
      setting.update_column(:token_prefixes, setting.token_prefixes.merge('instance_token_prefix' => 'gl'))

      expect { setting.reload.update!(instance_token_prefix: 'acme') }.not_to raise_error
    end
  end

  describe '.personal_access_tokens_disabled?' do
    it 'is false' do
      expect(setting.personal_access_tokens_disabled?).to be(false)
    end
  end

  context 'for security txt content' do
    it { is_expected.to validate_length_of(:security_txt_content).is_at_most(2048) }
  end

  context 'for ascii max includes' do
    it { is_expected.to validate_numericality_of(:asciidoc_max_includes).only_integer.is_greater_than_or_equal_to(0) }
    it { is_expected.to validate_numericality_of(:asciidoc_max_includes).only_integer.is_less_than_or_equal_to(64) }
  end

  describe 'after_commit callback' do
    before do
      allow(setting).to receive(:reset_deletion_warning_redis_key)
    end

    context 'when inactive_projects_delete_after_months changes' do
      it 'calls reset_deletion_warning_redis_key' do
        setting.update!(inactive_projects_delete_after_months: 6)
        expect(setting).to have_received(:reset_deletion_warning_redis_key)
      end
    end

    context 'when delete_inactive_projects changes from true to false' do
      it 'calls reset_deletion_warning_redis_key' do
        setting.update!(delete_inactive_projects: true)
        setting.update!(delete_inactive_projects: false)
        expect(setting).to have_received(:reset_deletion_warning_redis_key)
      end
    end

    context 'when delete_inactive_projects changes from false to true' do
      it 'does not call reset_deletion_warning_redis_key' do
        setting.update!(delete_inactive_projects: true)
        expect(setting).not_to have_received(:reset_deletion_warning_redis_key)
      end
    end

    context 'when there are no relevant changes' do
      it 'does not call reset_deletion_warning_redis_key' do
        setting.update!(default_artifacts_expire_in: 30)
        expect(setting).not_to have_received(:reset_deletion_warning_redis_key)
      end
    end
  end

  it_behaves_like 'TokenAuthenticatable' do
    let(:token_field) { :runners_registration_token }
  end

  describe '#database_reindexing' do
    let(:reindexing_settings) do
      {
        reindexing_minimum_index_size: 1.gigabyte,
        reindexing_minimum_relative_bloat_size: 0.2
      }
    end

    # valid json
    it { is_expected.to allow_value({}).for(:database_reindexing) }
    it { is_expected.to allow_value(reindexing_settings).for(:database_reindexing) }

    # invalid json
    it { is_expected.not_to allow_value({ reindexing_minimum_index_size: "3" }).for(:database_reindexing) }
    it { is_expected.not_to allow_value({ reindexing_minimum_relative_bloat_size: true }).for(:database_reindexing) }
  end

  describe '#ci_delete_pipelines_in_seconds_limit_human_readable_long' do
    it { expect(setting.ci_delete_pipelines_in_seconds_limit_human_readable_long).to eq('1 year') }
  end

  describe '#database_settings' do
    let(:valid_settings) do
      {
        background_operations_max_jobs: 10,
        pg_ash_sampling_enabled: true,
        pg_ash_sample_interval_seconds: 5
      }
    end

    # valid json
    it { is_expected.to allow_value({}).for(:database_settings) }
    it { is_expected.to allow_value(valid_settings).for(:database_settings) }

    # invalid json
    it { is_expected.not_to allow_value({ background_operations_max_jobs: 0 }).for(:database_settings) }
    it { is_expected.not_to allow_value({ background_operations_max_jobs: -1 }).for(:database_settings) }
    it { is_expected.not_to allow_value({ invalid_key: 10 }).for(:database_settings) }
    it { is_expected.not_to allow_value({ pg_ash_sampling_enabled: 'yes' }).for(:database_settings) }
    it { is_expected.not_to allow_value({ pg_ash_sample_interval_seconds: 0 }).for(:database_settings) }
    it { is_expected.not_to allow_value({ pg_ash_sample_interval_seconds: 61 }).for(:database_settings) }

    it 'sets the correct default value' do
      expect(setting.background_operations_max_jobs).to eq(10)
      expect(setting.pg_ash_sampling_enabled).to be(false)
      expect(setting.pg_ash_sample_interval_seconds).to eq(1)
    end
  end

  describe '#o11y_settings' do
    # valid json
    it { is_expected.to allow_value({}).for(:o11y_settings) }
    it { is_expected.to allow_value({ o11y_provisioner_url: 'https://provisioner.example.com' }).for(:o11y_settings) }

    # invalid json
    it { is_expected.not_to allow_value({ o11y_provisioner_url: 1 }).for(:o11y_settings) }
    it { is_expected.not_to allow_value({ o11y_provisioner_url: "https://#{'a' * 256}" }).for(:o11y_settings) }
    it { is_expected.not_to allow_value({ invalid_key: 'value' }).for(:o11y_settings) }

    describe '#o11y_provisioner_url' do
      it { is_expected.to allow_value('').for(:o11y_provisioner_url) }
      it { is_expected.to allow_value('https://provisioner.example.com/api/v1/provision_requests').for(:o11y_provisioner_url) }
      it { is_expected.not_to allow_value('not a url').for(:o11y_provisioner_url) }
      it { is_expected.not_to allow_value('ftp://provisioner.example.com').for(:o11y_provisioner_url) }
      it { is_expected.not_to allow_value('http://provisioner.example.com').for(:o11y_provisioner_url) }

      it 'is stored in o11y_settings' do
        setting.o11y_provisioner_url = 'https://provisioner.example.com'

        expect(setting.o11y_settings).to eq('o11y_provisioner_url' => 'https://provisioner.example.com')
      end
    end
  end

  describe '#o11y_provisioner_api_key' do
    let(:api_key) { SecureRandom.hex(32) }

    it { is_expected.to allow_value(nil).for(:o11y_provisioner_api_key) }
    it { is_expected.to allow_value(api_key).for(:o11y_provisioner_api_key) }
    it { is_expected.to allow_value('a' * 510).for(:o11y_provisioner_api_key) }
    it { is_expected.not_to allow_value('a' * 511).for(:o11y_provisioner_api_key) }

    it 'is a sensitive attribute, so audit events and serialization omit it' do
      expect(described_class.sensitive_attributes).to include(:o11y_provisioner_api_key)
    end

    it 'encrypts and decrypts the value' do
      setting.o11y_provisioner_api_key = api_key
      setting.save!

      encrypted_value = described_class.connection.select_value(
        "SELECT o11y_provisioner_api_key FROM application_settings WHERE id = #{setting.id}"
      )
      expect(encrypted_value).not_to include(api_key)

      setting.reload
      expect(setting.o11y_provisioner_api_key).to eq(api_key)
    end
  end

  describe '#custom_default_search_scope_set?' do
    context 'when it is set to empty string' do
      it 'returns false' do
        setting.update!(default_search_scope: '')

        expect(setting.custom_default_search_scope_set?).to be(false)
      end
    end

    context 'when no default is set' do
      it 'returns false' do
        setting.update!(default_search_scope: described_class::SEARCH_SCOPE_SYSTEM_DEFAULT)

        expect(setting.custom_default_search_scope_set?).to be(false)
      end
    end

    context 'when a default is set' do
      it 'returns true' do
        setting.update!(default_search_scope: 'users')

        expect(setting.custom_default_search_scope_set?).to be(true)
      end
    end
  end

  describe '#granular_tokens_enforced?' do
    subject(:granular_tokens_enforced?) { setting.granular_tokens_enforced? }

    context 'when enforce_granular_tokens is false' do
      before do
        setting.update!(enforce_granular_tokens: false)
      end

      it { is_expected.to be false }
    end

    context 'when enforce_granular_tokens is true' do
      context 'when granular_token_enforced_after is in the future' do
        before do
          setting.update!(
            enforce_granular_tokens: true,
            granular_tokens_enforced_after: 1.month.from_now.to_date
          )
        end

        it { is_expected.to be false }
      end

      context 'when granular_token_enforced_after is today' do
        before do
          setting.update!(
            enforce_granular_tokens: true,
            granular_tokens_enforced_after: Date.current
          )
        end

        it { is_expected.to be true }
      end

      context 'when granular_token_enforced_after is in the past' do
        before do
          setting.update_columns(
            personal_access_token_settings: {
              enforce_granular_tokens: true,
              granular_tokens_enforced_after: 1.month.ago.to_date
            }
          )

          setting.reload
        end

        it { is_expected.to be true }
      end
    end
  end

  describe '#latest_terms' do
    it 'returns the latest terms' do
      terms = create(:term)

      expect(setting.latest_terms).to eq(terms)
    end

    it 'memoizes the terms and does not re-query on subsequent calls', :aggregate_failures do
      create(:term)

      setting.latest_terms

      expect(ApplicationSetting::Term).not_to receive(:latest)
      expect { setting.latest_terms }.not_to exceed_query_limit(0)
    end

    it 'memoizes the absence of terms and does not re-query on subsequent calls', :aggregate_failures do
      setting.latest_terms

      expect(ApplicationSetting::Term).not_to receive(:latest)
      expect(setting.latest_terms).to be_nil
    end
  end

  describe '#reset_memoized_terms', :aggregate_failures do
    it 're-reads the terms after they change' do
      first_terms = create(:term)
      expect(setting.latest_terms).to eq(first_terms)

      newer_terms = create(:term)

      setting.reset_memoized_terms

      expect(setting.latest_terms).to eq(newer_terms)
    end
  end
end
