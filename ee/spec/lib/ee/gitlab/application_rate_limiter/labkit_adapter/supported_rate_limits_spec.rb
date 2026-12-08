# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits,
  :clean_gitlab_redis_rate_limiting, :prometheus, feature_category: :rate_limiting do
  subject(:all) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.all }

  describe '.all' do
    it 'merges EE-only keys on top of the CE registry' do
      expect(all).to include(
        :ai_catalog_item_consumer_bulk_create,
        :ai_catalog_item_consumer_create,
        :ai_catalog_item_consumer_delete,
        :ai_catalog_item_report,
        :ai_catalog_save,
        :ai_catalog_service_account_creation,
        :ai_model_selection_namespace_update,
        :ai_tool_rules_bulk_update,
        :ai_users_per_ip,
        :artifact_registry_namespace_provisioning,
        :audit_event_streaming_destination_mutation,
        :billed_users_scan_per_day,
        :billed_users_scan_per_hour,
        :billed_users_scan_per_minute,
        :budget_cap_update_per_day,
        :budget_cap_update_per_hour,
        :budget_cap_update_per_minute,
        :card_fp_phone_verification_transactions_limit,
        :ci_minutes_usage_projects_per_hour,
        :ci_minutes_usage_projects_per_minute,
        :code_suggestions_connection_details,
        :code_suggestions_direct_access,
        :container_scanning_for_registry_scans,
        :create_duo_otel_workflow,
        :credit_card_verification_check_for_reuse,
        :credits_usage_per_day,
        :credits_usage_per_hour,
        :credits_usage_per_minute,
        :custom_dashboard_write,
        :dast_configuration_show,
        :dependency_management_scheduler_reschedule,
        :dependency_management_scheduler_run,
        :dependency_scanning_sbom_scan_api_download,
        :dependency_scanning_sbom_scan_api_reuse,
        :dependency_scanning_sbom_scan_api_throttling,
        :dependency_scanning_sbom_scan_api_upload,
        :dial_code_phone_verification_transactions_limit,
        :duo_code_review_mention,
        :duo_code_review_mention_limit_notice,
        :duo_workflow_direct_access,
        :duo_workflow_project_search,
        :duo_workflow_session_file_upload,
        :duo_workflow_unauthorized_access,
        :gitlab_subscriptions_preview_billable_user_change,
        :govern_policy_impact,
        :hand_raise_lead_create,
        :hard_phone_verification_transactions_limit,
        :insights_query,
        :issues_analytics,
        :mcp_security_read,
        :mcp_security_write,
        :merge_train_removal,
        :orbit_indexing_status,
        :orbit_item_counts,
        :orbit_query,
        :package_metadata,
        :partner_aws_api,
        :partner_gcp_api,
        :partner_postman_api,
        :refresh_billable_users,
        :scanned_resources_csv_download,
        :scanned_resources_graphql,
        :seat_usage_export,
        :secrets_manager_entitlement_refresh,
        :secrets_manager_initialize,
        :security_policies_resync,
        :semantic_code_search_ad_hoc_indexing,
        :semantic_search_rate_limit,
        :soft_phone_verification_transactions_limit,
        :subscription_usage_per_day,
        :subscription_usage_per_hour,
        :subscription_usage_per_minute,
        :subscriptions_payment_form,
        :subscriptions_validate_payment_method,
        :third_party_agents_direct_access,
        :validity_checks_raw_token_vendor_calls_by_namespace,
        :validity_checks_raw_token_vendor_calls_by_user,
        :virtual_registries_endpoints_api_limit,
        :vulnerability_bulk_dismiss,
        :vulnerability_bulk_dismiss_hourly,
        :vulnerability_severity_override,
        :vulnerability_severity_override_hourly
      )
    end

    it 'preserves CE entries' do
      expect(all).to include(:pipelines_create, :ai_action, :web_hook_test)
    end

    # EE.rate_limits overrides the threshold/interval of these two CE keys, so
    # the registry must override their limit/period too while keeping the CE
    # structural fields (otherwise the new resolve-from-registry path would
    # diverge from the legacy hash under EE).
    it "overrides only the limit/period of CE keys that EE's rate_limits overrides", :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:code_suggestions_api_endpoint)).to eq(60)
      expect(supported_rate_limits.period_for(:code_suggestions_api_endpoint)).to eq(1.minute)

      expect(supported_rate_limits.limit_for(:geo_proxy)).to eq(3600)
      expect(supported_rate_limits.period_for(:geo_proxy)).to eq(1.minute)
    end

    it 'limits Artifact Registry handle claims to 10 an hour per organization', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:artifact_registry_namespace_provisioning)).to eq(10)
      expect(supported_rate_limits.period_for(:artifact_registry_namespace_provisioning)).to eq(1.hour)
      expect(supported_rate_limits.rule_for(:artifact_registry_namespace_provisioning).characteristics)
        .to eq(%i[organization])
    end

    it 'limits raw-token validity checks per user and per top-level namespace', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:validity_checks_raw_token_api)).to eq(60)
      expect(supported_rate_limits.period_for(:validity_checks_raw_token_api)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:validity_checks_raw_token_api).characteristics).to eq(%i[user])

      expect(supported_rate_limits.limit_for(:validity_checks_raw_token_namespace_api)).to eq(120)
      expect(supported_rate_limits.period_for(:validity_checks_raw_token_namespace_api)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:validity_checks_raw_token_namespace_api).characteristics)
        .to eq(%i[namespace])
    end

    it 'limits raw-token vendor calls per user and per top-level namespace and vendor', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:validity_checks_raw_token_vendor_calls_by_user)).to eq(10)
      expect(supported_rate_limits.period_for(:validity_checks_raw_token_vendor_calls_by_user)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:validity_checks_raw_token_vendor_calls_by_user).characteristics)
        .to eq(%i[user])

      expect(supported_rate_limits.limit_for(:validity_checks_raw_token_vendor_calls_by_namespace)).to eq(20)
      expect(supported_rate_limits.period_for(:validity_checks_raw_token_vendor_calls_by_namespace)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:validity_checks_raw_token_vendor_calls_by_namespace).characteristics)
        .to eq(%i[namespace vendor])
    end

    it 'stages secrets manager initializations per top-level group behind a feature flag', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      root_namespace = build_stubbed(:group)

      expect(supported_rate_limits.limit_for(:secrets_manager_initialize)).to eq(30)
      expect(supported_rate_limits.period_for(:secrets_manager_initialize)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:secrets_manager_initialize).characteristics).to eq(%i[namespace])
      expect(supported_rate_limits).to be_staged(:secrets_manager_initialize)
      expect(supported_rate_limits.enforced?(:secrets_manager_initialize, { namespace: root_namespace })).to be(true)

      stub_feature_flags(secrets_manager_initialize_rate_limit: false)

      expect(supported_rate_limits.enforced?(:secrets_manager_initialize, { namespace: root_namespace })).to be(false)
    end

    describe 'secrets_manager_initialize counter', :freeze_time do
      let(:root_namespace) { build_stubbed(:group) }
      let(:other_root_namespace) { build_stubbed(:group) }

      def throttled?(namespace)
        Gitlab::ApplicationRateLimiter.throttled?(:secrets_manager_initialize, scope: { namespace: namespace })
      end

      def use_up_quota(namespace)
        Array.new(30) { throttled?(namespace) }
      end

      it 'blocks the 31st initialization in a minute for the same top-level group', :aggregate_failures do
        expect(use_up_quota(root_namespace)).to eq(Array.new(30, false))
        expect(throttled?(root_namespace)).to be(true)
      end

      it 'counts each top-level group separately' do
        use_up_quota(root_namespace)

        expect(throttled?(other_root_namespace)).to be(false)
      end

      context 'when the secrets_manager_initialize_rate_limit flag is disabled' do
        before do
          stub_feature_flags(secrets_manager_initialize_rate_limit: false)
        end

        it 'does not block initializations over the limit' do
          use_up_quota(root_namespace)

          expect(throttled?(root_namespace)).to be(false)
        end
      end
    end

    it 'stages AI Catalog service account creation per top-level group behind a feature flag', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      group = create(:group)
      other_group = create(:group)

      expect(supported_rate_limits.limit_for(:ai_catalog_service_account_creation)).to eq(50)
      expect(supported_rate_limits.period_for(:ai_catalog_service_account_creation)).to eq(1.hour)
      expect(supported_rate_limits.rule_for(:ai_catalog_service_account_creation).characteristics).to eq(%i[group])
      expect(supported_rate_limits).to be_staged(:ai_catalog_service_account_creation)
      expect(supported_rate_limits.enforced?(:ai_catalog_service_account_creation, { group: group })).to be(true)

      stub_feature_flags(enforce_ai_catalog_service_account_creation_rate_limit: other_group)

      expect(supported_rate_limits.enforced?(:ai_catalog_service_account_creation, { group: group })).to be(false)
      expect(supported_rate_limits.enforced?(:ai_catalog_service_account_creation, { group: other_group }))
        .to be(true)
    end

    describe 'ai_catalog_service_account_creation counter', :freeze_time do
      let(:group) { build_stubbed(:group) }
      let(:other_group) { build_stubbed(:group) }

      def throttled?(group)
        Gitlab::ApplicationRateLimiter.throttled?(:ai_catalog_service_account_creation, scope: { group: group })
      end

      def use_up_quota(group)
        Array.new(50) { throttled?(group) }
      end

      it 'blocks the 51st service account in an hour for the same top-level group', :aggregate_failures do
        expect(use_up_quota(group)).to eq(Array.new(50, false))
        expect(throttled?(group)).to be(true)
      end

      it 'counts each top-level group separately' do
        use_up_quota(group)

        expect(throttled?(other_group)).to be(false)
      end

      context 'when the enforce_ai_catalog_service_account_creation_rate_limit flag is disabled' do
        before do
          stub_feature_flags(enforce_ai_catalog_service_account_creation_rate_limit: false)
        end

        it 'only logs and does not block service accounts over the limit' do
          use_up_quota(group)

          expect(throttled?(group)).to be(false)
        end
      end
    end

    it 'reads the subscription usage limits from the application settings', :aggregate_failures do
      stub_application_setting(
        subscription_usage_per_minute_limit: 5,
        subscription_usage_per_hour_limit: 6,
        subscription_usage_per_day_limit: 7
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        subscription_usage_per_minute: [5, 1.minute],
        subscription_usage_per_hour: [6, 1.hour],
        subscription_usage_per_day: [7, 1.day]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'reads the budget cap updates limits from the application settings', :aggregate_failures do
      stub_application_setting(
        budget_cap_update_per_minute_limit: 5,
        budget_cap_update_per_hour_limit: 6,
        budget_cap_update_per_day_limit: 7
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        budget_cap_update_per_minute: [5, 1.minute],
        budget_cap_update_per_hour: [6, 1.hour],
        budget_cap_update_per_day: [7, 1.day]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'stages the payment form limits behind a feature flag, from the application settings',
      :aggregate_failures do
      stub_application_setting(
        subscriptions_payment_form_per_hour_limit: 5,
        subscriptions_validate_payment_method_per_hour_limit: 6
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        subscriptions_payment_form: 5,
        subscriptions_validate_payment_method: 6
      }.each do |key, limit|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(1.hour)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user ip])
        expect(supported_rate_limits).to be_staged(key)
        expect(supported_rate_limits.enforced?(key, { ip: '127.0.0.1' })).to be(true)
      end

      stub_feature_flags(enforce_subscriptions_payment_form_rate_limits: false)

      %i[subscriptions_payment_form subscriptions_validate_payment_method].each do |key|
        expect(supported_rate_limits.enforced?(key, { ip: '127.0.0.1' })).to be(false)
      end
    end

    it 'reads the compute usage projects limits from the application settings', :aggregate_failures do
      stub_application_setting(
        ci_minutes_usage_projects_per_minute_limit: 5,
        ci_minutes_usage_projects_per_hour_limit: 6
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        ci_minutes_usage_projects_per_minute: [5, 1.minute],
        ci_minutes_usage_projects_per_hour: [6, 1.hour]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'reads the credits usage limits from the application settings', :aggregate_failures do
      stub_application_setting(
        credits_usage_per_minute_limit: 5,
        credits_usage_per_hour_limit: 6,
        credits_usage_per_day_limit: 7
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        credits_usage_per_minute: [5, 1.minute],
        credits_usage_per_hour: [6, 1.hour],
        credits_usage_per_day: [7, 1.day]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'reads the trial and hand-raise lead limits from the application settings', :aggregate_failures do
      stub_application_setting(trial_create_limit: 5, hand_raise_lead_create_limit: 6)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        trial_create: [5, 1.hour],
        hand_raise_lead_create: [6, 1.hour]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'reads the bulk add-on seat assignment limit from the application settings', :aggregate_failures do
      stub_application_setting(user_add_on_assignment_bulk_create_limit: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      key = :user_add_on_assignment_bulk_create

      expect(supported_rate_limits.limit_for(key)).to eq(5)
      expect(supported_rate_limits.period_for(key)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
      expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
    end

    it 'reads the vulnerability bulk dismissal limits from the application settings', :aggregate_failures do
      stub_application_setting(
        vulnerability_bulk_dismiss_per_minute_limit: 5,
        vulnerability_bulk_dismiss_per_hour_limit: 6
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        vulnerability_bulk_dismiss: [5, 1.minute],
        vulnerability_bulk_dismiss_hourly: [6, 1.hour]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
        expect(supported_rate_limits.rule_for(key).action).to eq(:limit)
      end
    end

    it 'limits auto-remediation scheduler runs and reschedules to one per 5 minutes per project',
      :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      %i[dependency_management_scheduler_run dependency_management_scheduler_reschedule].each do |key|
        expect(supported_rate_limits.limit_for(key)).to eq(1)
        expect(supported_rate_limits.period_for(key)).to eq(5.minutes)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[project])
      end
    end

    it 'stages billed users scans per user and namespace in 3 windows from the application settings',
      :aggregate_failures do
      stub_application_setting(
        billed_users_scan_per_minute_limit: 5,
        billed_users_scan_per_hour_limit: 6,
        billed_users_scan_per_day_limit: 7
      )
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      {
        billed_users_scan_per_minute: [5, 1.minute],
        billed_users_scan_per_hour: [6, 1.hour],
        billed_users_scan_per_day: [7, 1.day]
      }.each do |key, (limit, period)|
        expect(supported_rate_limits.limit_for(key)).to eq(limit)
        expect(supported_rate_limits.period_for(key)).to eq(period)
        expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user namespace])
        expect(supported_rate_limits.staged?(key)).to be(true)
      end
    end

    it 'stages seat usage exports per user and namespace hourly from the application settings', :aggregate_failures do
      stub_application_setting(seat_usage_export_limit: 8)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:seat_usage_export)).to eq(8)
      expect(supported_rate_limits.period_for(:seat_usage_export)).to eq(1.hour)
      expect(supported_rate_limits.rule_for(:seat_usage_export).characteristics).to eq(%i[user namespace])
      expect(supported_rate_limits.staged?(:seat_usage_export)).to be(true)
    end

    it 'enforces the billed users scan keys only for namespaces with the flag enabled', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      enabled_namespace = build_stubbed(:group)
      other_namespace = build_stubbed(:group)
      stub_feature_flags(enforce_billed_users_scan_rate_limits: enabled_namespace)

      %i[
        billed_users_scan_per_minute billed_users_scan_per_hour billed_users_scan_per_day seat_usage_export
      ].each do |key|
        expect(supported_rate_limits.enforced?(key, { namespace: enabled_namespace })).to be(true)
        expect(supported_rate_limits.enforced?(key, { namespace: other_namespace })).to be(false)
      end
    end

    it 'reads the auto-remediation scheduler period from the application settings', :aggregate_failures do
      stub_application_setting(security_update_scheduler_project_period_in_seconds: 60)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.period_for(:dependency_management_scheduler_run)).to eq(60)
      expect(supported_rate_limits.period_for(:dependency_management_scheduler_reschedule)).to eq(60)
    end

    it 'stages preview billable user changes per user behind a feature flag, from the application settings',
      :aggregate_failures do
      stub_application_setting(preview_billable_user_change_limit: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      user = build_stubbed(:user)
      key = :gitlab_subscriptions_preview_billable_user_change

      expect(supported_rate_limits.limit_for(key)).to eq(5)
      expect(supported_rate_limits.period_for(key)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
      expect(supported_rate_limits).to be_staged(key)
      expect(supported_rate_limits.enforced?(key, { user: user })).to be(true)

      stub_feature_flags(preview_billable_user_change_rate_limit: false)

      expect(supported_rate_limits.enforced?(key, { user: user })).to be(false)
    end

    it 'reads the Orbit limits from the application settings', :aggregate_failures do
      stub_application_setting(orbit_query_limit: 5, orbit_indexing_status_limit: 6, orbit_item_counts_limit: 7)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:orbit_query)).to eq(5)
      expect(supported_rate_limits.limit_for(:orbit_indexing_status)).to eq(6)
      expect(supported_rate_limits.limit_for(:orbit_item_counts)).to eq(7)
    end

    it 'limits Insights queries per minute by user or IP and namespace, from the application settings',
      :aggregate_failures do
      stub_application_setting(insights_query_limit: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:insights_query)).to eq(5)
      expect(supported_rate_limits.period_for(:insights_query)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:insights_query).characteristics).to eq(%i[user ip namespace])
    end

    it 'stages merge train removals per user behind a feature flag, from the application settings',
      :aggregate_failures do
      stub_application_setting(merge_train_removal_limit_per_user: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      user = build_stubbed(:user)

      expect(supported_rate_limits.limit_for(:merge_train_removal)).to eq(5)
      expect(supported_rate_limits.period_for(:merge_train_removal)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:merge_train_removal).characteristics).to eq(%i[user])
      expect(supported_rate_limits).to be_staged(:merge_train_removal)
      expect(supported_rate_limits.enforced?(:merge_train_removal, { user: user })).to be(true)

      stub_feature_flags(rate_limit_merge_train_removal: false)

      expect(supported_rate_limits.enforced?(:merge_train_removal, { user: user })).to be(false)
    end

    it 'stages third-party agents direct access per user behind a feature flag, from the application settings',
      :aggregate_failures do
      stub_application_setting(third_party_agents_direct_access_limit: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
      user = build_stubbed(:user)
      key = :third_party_agents_direct_access

      expect(supported_rate_limits.limit_for(key)).to eq(5)
      expect(supported_rate_limits.period_for(key)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(key).characteristics).to eq(%i[user])
      expect(supported_rate_limits).to be_staged(key)
      expect(supported_rate_limits.enforced?(key, { user: user })).to be(true)

      stub_feature_flags(third_party_agents_direct_access_rate_limit: false)

      expect(supported_rate_limits.enforced?(key, { user: user })).to be(false)
    end

    it 'limits Issue Analytics requests per minute by user or IP and namespace, from the application settings',
      :aggregate_failures do
      stub_application_setting(issues_analytics_limit: 5)
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:issues_analytics)).to eq(5)
      expect(supported_rate_limits.period_for(:issues_analytics)).to eq(1.minute)
      expect(supported_rate_limits.rule_for(:issues_analytics).characteristics).to eq(%i[user ip namespace])
    end

    describe 'issues_analytics enforcement' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: root_group) }

      let(:supported_rate_limits) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits }

      it 'enforces when the flag is enabled for the root ancestor of the namespace', :aggregate_failures do
        stub_feature_flags(issues_analytics_rate_limit_enforce: root_group)

        expect(supported_rate_limits.enforced?(:issues_analytics, { namespace: subgroup })).to be(true)
        expect(supported_rate_limits.enforced?(:issues_analytics, { namespace: create(:group) })).to be(false)
      end

      it 'does not enforce when the scope has no namespace' do
        stub_feature_flags(issues_analytics_rate_limit_enforce: root_group)

        expect(supported_rate_limits.enforced?(:issues_analytics, {})).to be(false)
      end
    end

    it 'builds a cached limiter for an EE-only key' do
      limiter = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
        .limiter_for(:ai_catalog_item_report)

      expect(limiter).to be_a(::Labkit::RateLimit::Limiter)
      expect(limiter).to be(
        Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.limiter_for(:ai_catalog_item_report)
      )
    end

    it 'builds limiters from EE-overridden CE registry values' do
      user = build_stubbed(:user)
      limiter = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
        .limiter_for(:code_suggestions_api_endpoint)

      60.times do
        expect(limiter.check({ user: user.id }).exceeded?).to be(false)
      end

      expect(limiter.check({ user: user.id }).exceeded?).to be(true)
    end

    it 'lets the labkit adapter dispatch an EE key through run!' do
      user = build_stubbed(:user)

      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:ai_catalog_item_report, scope: { user: user })

      expected_key = "labkit:rl:{applimiter_ai_catalog_item_report" \
        ":limit_ai_catalog_item_reports_by_user:user:#{user.id}}"
      count = Gitlab::Redis::RateLimiting.with { |r| r.get(expected_key) }

      expect(count.to_i).to eq(1)
    end

    it 'gives an EE-only key the same synthetic bypass rule as CE keys', :aggregate_failures do
      user = build_stubbed(:user)

      result = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
        .limiter_for(:ai_catalog_item_report)
        .check({ user: user.id, bypass_header: '1' })

      expect(result.skipped?).to be(true)
      expect(result.rule.name).to eq('ai_catalog_item_report_bypass')

      count = Gitlab::Redis::RateLimiting.with do |r|
        r.get("labkit:rl:{applimiter_ai_catalog_item_report:limit_ai_catalog_item_reports_by_user:user:#{user.id}}")
      end
      expect(count).to be_nil
    end

    it 'does not skip an EE-only key for a Boolean bypass_header (only the exact string "1" matches)' do
      user = build_stubbed(:user)

      result = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits
        .limiter_for(:ai_catalog_item_report)
        .check({ user: user.id, bypass_header: true })

      expect(result.skipped?).to be(false)
    end

    it 'routes a set-mode application key end-to-end as SADD/SCARD' do
      user = build_stubbed(:user)
      project_a = build_stubbed(:project)
      project_b = build_stubbed(:project)

      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:unique_project_downloads_for_application,
        scope: { user: user }, context: { resource_id: project_a.id, threshold: 5, interval: 600 })
      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:unique_project_downloads_for_application,
        scope: { user: user }, context: { resource_id: project_b.id, threshold: 5, interval: 600 })

      expected_key = "labkit:rl:{applimiter_unique_project_downloads_for_application" \
        ":limit_unique_project_downloads_by_user:user:#{user.id}}"
      members = Gitlab::Redis::RateLimiting.with { |r| r.smembers(expected_key) }

      expect(members).to contain_exactly(project_a.id.to_s, project_b.id.to_s)
    end

    # Regression guard for the BaseThrottleService flow: initialize calls
    # rate_limited?(peek: true) and execute calls rate_limited?, so every
    # request invokes the same key twice. If peek accidentally SADDed, the
    # Redis SET would carry 2x cardinality per request and ban users at
    # half the configured threshold.
    it 'does not SADD on peek when both peek and check share the same call site' do
      user = build_stubbed(:user)
      project = build_stubbed(:project)
      allow(Gitlab::CurrentSettings.current_application_settings).to receive_messages(
        max_number_of_repository_downloads: 10,
        max_number_of_repository_downloads_within_time_period: 600
      )

      Gitlab::ApplicationRateLimiter.throttled?(:unique_project_downloads_for_application,
        scope: { user: user }, resource: project, threshold: 10, interval: 600, peek: true)
      Gitlab::ApplicationRateLimiter.throttled?(:unique_project_downloads_for_application,
        scope: { user: user }, resource: project, threshold: 10, interval: 600)

      expected_key = "labkit:rl:{applimiter_unique_project_downloads_for_application" \
        ":limit_unique_project_downloads_by_user:user:#{user.id}}"
      members = Gitlab::Redis::RateLimiting.with { |r| r.smembers(expected_key) }

      expect(members).to contain_exactly(project.id.to_s)
    end

    it 'routes a set-mode namespace key with a user+namespace bucket' do
      user = build_stubbed(:user)
      namespace = build_stubbed(:group)
      project = build_stubbed(:project)

      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:unique_project_downloads_for_namespace,
        scope: { user: user, namespace: namespace },
        context: { resource_id: project.id, threshold: 10, interval: 600 })

      expected_key = "labkit:rl:{applimiter_unique_project_downloads_for_namespace" \
        ":limit_unique_project_downloads_by_user_namespace" \
        ":user:#{user.id}:namespace:#{namespace.id}}"
      members = Gitlab::Redis::RateLimiting.with { |r| r.smembers(expected_key) }

      expect(members).to contain_exactly(project.id.to_s)
    end

    it 'lets the labkit adapter peek-dispatch an EE key with a Symbol :global scope' do
      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:hard_phone_verification_transactions_limit,
        scope: { scope: :global })

      expect(
        Gitlab::ApplicationRateLimiter::LabkitAdapter.run_peek!(
          :hard_phone_verification_transactions_limit, scope: { scope: :global }
        )
      ).to be(false)

      expected_key = "labkit:rl:{applimiter_hard_phone_verification_transactions_limit" \
        ":limit_hard_phone_verification_transactions_by_scope:scope:global}"
      count = Gitlab::Redis::RateLimiting.with { |r| r.get(expected_key) }

      expect(count.to_i).to eq(1)
    end

    it 'counts phone verification transactions per dial code' do
      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:dial_code_phone_verification_transactions_limit,
        scope: { international_dial_code: 44 }, context: { threshold: 10 })

      expected_key = "labkit:rl:{applimiter_dial_code_phone_verification_transactions_limit" \
        ":limit_phone_verification_transactions_by_dial_code:international_dial_code:44}"
      count = Gitlab::Redis::RateLimiting.with { |r| r.get(expected_key) }

      expect(count.to_i).to eq(1)
    end

    it 'counts phone verification transactions per card fingerprint' do
      Gitlab::ApplicationRateLimiter::LabkitAdapter.run!(:card_fp_phone_verification_transactions_limit,
        scope: { stripe_card_fingerprint: 'card_fingerprint' })

      expected_key = "labkit:rl:{applimiter_card_fp_phone_verification_transactions_limit" \
        ":limit_phone_verification_transactions_by_card_fingerprint:stripe_card_fingerprint:card_fingerprint}"
      count = Gitlab::Redis::RateLimiting.with { |r| r.get(expected_key) }

      expect(count.to_i).to eq(1)
    end

    it 'limits AI audit event ingest per user and per top-level namespace', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      expect(supported_rate_limits.limit_for(:ai_duo_workflow_audit_event_ingest)).to eq(120)
      expect(supported_rate_limits.limit_for(:ai_audit_event_ingest_by_top_level_namespace)).to eq(20_000)
    end

    it 'counts AI audit events for a top-level namespace by the events in each request' do
      namespace = build_stubbed(:group)
      scope = { namespace: namespace }

      2.times do
        Gitlab::ApplicationRateLimiter.throttled?(:ai_audit_event_ingest_by_top_level_namespace, scope: scope,
          cost: 300)
      end

      expected_key = "labkit:rl:{applimiter_ai_audit_event_ingest_by_top_level_namespace" \
        ":limit_ai_audit_event_ingest_by_top_level_namespace:namespace:#{namespace.id}}"
      count = Gitlab::Redis::RateLimiting.with { |r| r.get(expected_key) }

      expect(count.to_f).to eq(600)
    end
  end
end
