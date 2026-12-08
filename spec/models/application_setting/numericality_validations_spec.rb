# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :settings do # rubocop:disable RSpec/SpecFilePathFormat -- split from application_setting_spec.rb by topic
  subject(:setting) { described_class.create_from_defaults }

  describe 'validations' do
    context 'for non-null integer attributes starting from 0' do
      where(:attribute) do
        %i[
          bitbucket_server_import_limit
          bulk_import_max_download_file_size
          ci_max_includes
          ci_max_total_yaml_size_bytes
          container_registry_cleanup_tags_service_max_list_size
          container_registry_delete_tags_service_timeout
          container_registry_expiration_policies_worker_capacity
          decompress_archive_file_timeout
          dependency_proxy_ttl_group_policy_worker_capacity
          downstream_pipeline_trigger_limit_per_project_user_sha
          environment_delete_rows_limit_per_user
          feature_flag_user_list_write_bytes_limit_per_user
          pipeline_delete_limit_per_user_project
          git_push_per_project_limit
          gitea_import_limit
          github_gists_import_limit
          gitlab_shell_operation_limit
          gitlab_shell_operation_per_actor_limit
          glql_db_seconds_per_ip_limit
          glql_db_seconds_per_query_limit
          glql_db_seconds_per_user_limit
          glql_duo_db_seconds_per_user_limit
          group_api_limit
          group_projects_api_limit
          group_shared_groups_api_limit
          groups_api_limit
          inactive_projects_min_size_mb
          issuable_csv_import_limit
          issues_create_limit
          work_item_move_limit
          job_cancel_limit_per_user_project
          job_erase_limit_per_user_project
          job_play_limit_per_user_project
          job_retry_limit_per_user_project
          jobs_per_stage_page_size
          label_delete_limit
          max_decompressed_archive_size
          max_export_size
          max_import_record_size
          max_import_remote_file_size
          max_import_size
          max_pages_custom_domains_per_project
          max_refs_per_push
          max_terraform_state_size_bytes
          markdown_upload_limit_megabytes_per_day
          members_delete_limit
          merge_requests_update_limit
          milestone_destroy_limit
          notes_create_limit
          pages_deployments_api_limit
          pages_extra_deployments_default_expiry_seconds
          package_registry_cleanup_policies_worker_capacity
          packages_cleanup_package_file_worker_capacity
          pipeline_cancel_limit_per_user_project
          pipeline_limit_per_project_user_sha
          pipeline_retry_limit_per_user_project
          pipeline_schedule_management_limit_per_user
          pipeline_trigger_management_limit_per_user
          create_organization_api_limit
          delete_merged_branches_limit
          cross_reference_checks_limit
          project_api_limit
          project_create_limit
          group_create_limit
          group_deletion_jobs_concurrency_limit
          group_relations_export_download_limit
          group_relations_export_limit
          project_deletion_jobs_concurrency_limit
          project_export_limit_per_root_namespace
          project_relations_export_download_limit
          project_relations_export_limit
          project_repositories_archive_limit
          project_repositories_archive_unauthenticated_limit
          project_repositories_blame_limit
          project_repositories_blame_unauthenticated_limit
          project_repositories_blobs_batch_limit
          project_repository_commits_api_limit
          project_repositories_compare_limit
          project_repositories_compare_unauthenticated_limit
          projects_api_limit
          projects_api_rate_limit_unauthenticated
          protected_branch_write_limit
          raw_blob_request_limit
          raw_blob_request_limit_unauthenticated
          release_evidence_collections_limit_per_user
          release_writes_limit_per_project
          release_writes_limit_per_user
          repository_read_request_limit
          repository_read_request_limit_unauthenticated
          repository_read_request_limit_unauthenticated_per_namespace
          runner_jobs_request_api_limit
          runner_jobs_patch_trace_api_limit
          runner_jobs_endpoints_api_limit
          runner_job_list_completed_statuses_limit_per_user
          runner_job_list_project_filtered_limit_per_user
          runner_manager_creation_limit
          runner_manager_list_limit_per_user
          search_rate_limit
          search_rate_limit_unauthenticated
          sidekiq_job_limiter_compression_threshold_bytes
          sidekiq_job_limiter_limit_bytes
          terminal_max_session_time
          todos_list_api_limit
          user_contributed_projects_api_limit
          user_projects_api_limit
          user_starred_projects_api_limit
          users_get_by_id_limit
          users_api_limit_followers
          users_api_limit_following
          users_api_limit_status
          users_api_limit_ssh_keys
          users_api_limit_ssh_key
          users_api_limit_gpg_keys
          users_api_limit_gpg_key
          git_push_pipeline_limit
          pipeline_limit_per_user
          group_hooks_create_limit
          discussions_resolve_limit
          merge_request_closes_issues_request_limit
          merge_request_diff_download_request_limit
          merge_request_notes_index_unauthenticated_limit
          merge_requests_create_limit
          merge_requests_merge_ref_limit
          merge_requests_rebase_limit
          draft_notes_create_limit
          notes_update_limit
          pages_domain_create_limit
          pages_domain_verify_limit
          merge_requests_read_diffs_limit
          project_hooks_create_limit
          system_hooks_create_limit
          web_hook_event_resend_limit
          web_hook_test_limit
          wiki_read_request_limit_unauthenticated
          merge_request_diffs_page_request_limit
          merge_request_diff_resources_request_limit
          graphql_participant_fields_request_limit
          participant_walk_seconds_limit
          work_item_hierarchy_add_children_limit
          work_item_update_limit
          track_namespace_visits_limit
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).only_integer.is_greater_than_or_equal_to(0) }
        it { is_expected.not_to allow_value(nil).for(attribute) }
      end
    end

    context 'for non-null numerical attributes starting from 0' do
      where(:attribute) do
        %i[
          push_event_hooks_limit
          push_event_activities_limit
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).is_greater_than_or_equal_to(0) }
        it { is_expected.not_to allow_value(nil).for(attribute) }
      end
    end

    context 'for non-null integer attributes starting from 1' do
      where(:attribute) do
        %i[
          helm_max_packages_count
          autocomplete_users_limit
          autocomplete_users_unauthenticated_limit
          bulk_import_concurrent_pipeline_batch_limit
          code_suggestions_api_rate_limit
          concurrent_bitbucket_import_jobs_limit
          concurrent_bitbucket_server_import_jobs_limit
          concurrent_pull_request_import_jobs_limit
          concurrent_github_import_jobs_limit
          concurrent_relation_export_limit
          container_registry_token_expire_delay
          diff_max_commits
          diff_max_versions
          housekeeping_optimize_repository_period
          max_artifacts_size
          max_artifacts_content_include_size
          max_attachment_size
          max_yaml_depth
          max_yaml_size_bytes
          namespace_aggregation_schedule_lease_duration_in_seconds
          project_jobs_api_rate_limit
          relation_export_batch_size
          session_expire_delay
          snippet_size_limit
          throttle_authenticated_api_period_in_seconds
          throttle_authenticated_api_requests_per_period
          throttle_authenticated_dependency_proxy_period_in_seconds
          throttle_authenticated_dependency_proxy_requests_per_period
          throttle_authenticated_deprecated_api_period_in_seconds
          throttle_authenticated_deprecated_api_requests_per_period
          throttle_authenticated_files_api_period_in_seconds
          throttle_authenticated_files_api_requests_per_period
          throttle_authenticated_git_http_requests_per_period
          throttle_authenticated_git_http_period_in_seconds
          throttle_authenticated_git_lfs_period_in_seconds
          throttle_authenticated_git_lfs_requests_per_period
          throttle_authenticated_packages_api_period_in_seconds
          throttle_authenticated_packages_api_requests_per_period
          throttle_authenticated_web_period_in_seconds
          throttle_authenticated_web_requests_per_period
          throttle_protected_paths_period_in_seconds
          throttle_protected_paths_requests_per_period
          throttle_unauthenticated_api_period_in_seconds
          throttle_unauthenticated_api_requests_per_period
          throttle_unauthenticated_deprecated_api_period_in_seconds
          throttle_unauthenticated_deprecated_api_requests_per_period
          throttle_unauthenticated_files_api_period_in_seconds
          throttle_unauthenticated_files_api_requests_per_period
          throttle_unauthenticated_git_http_period_in_seconds
          throttle_unauthenticated_git_http_requests_per_period
          throttle_unauthenticated_packages_api_period_in_seconds
          throttle_unauthenticated_packages_api_requests_per_period
          throttle_unauthenticated_period_in_seconds
          throttle_unauthenticated_requests_per_period
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).only_integer.is_greater_than(0) }
        it { is_expected.not_to allow_value(nil).for(attribute) }
      end
    end

    context 'for null integer attributes starting from 1' do
      where(:attribute) do
        %i[
          failed_login_attempts_unlock_period_in_minutes
          external_pipeline_validation_service_timeout
          max_login_attempts
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).only_integer.is_greater_than(0).allow_nil }
      end
    end
  end
end
