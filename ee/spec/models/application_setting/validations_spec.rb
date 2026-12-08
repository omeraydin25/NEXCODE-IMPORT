# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :shared do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- application settings specs mutate instance AI settings stored on the default organization

  subject(:setting) { described_class.create_from_defaults }

  describe 'validations' do
    describe 'mirror', feature_category: :source_code_management do
      it { is_expected.to validate_numericality_of(:mirror_max_delay).only_integer }
      it { is_expected.not_to allow_value(nil).for(:mirror_max_delay) }
      it { is_expected.not_to allow_value(0).for(:mirror_max_delay) }
      it { is_expected.not_to allow_value((Gitlab::Mirror::MIN_DELAY - 1.minute) / 60).for(:mirror_max_delay) }

      it { is_expected.to validate_numericality_of(:mirror_max_capacity).only_integer.is_greater_than(0) }
      it { is_expected.not_to allow_value(nil).for(:mirror_max_capacity) }

      it { is_expected.to validate_numericality_of(:mirror_capacity_threshold).only_integer.is_greater_than(0) }
      it { is_expected.not_to allow_value(nil).for(:mirror_capacity_threshold) }
      it { is_expected.not_to allow_value(setting.mirror_max_capacity + 1).for(:mirror_capacity_threshold) }
      it { is_expected.to allow_value(nil).for(:custom_project_templates_group_id) }

      it { is_expected.not_to allow_value(nil).for(:observability_backend_ssl_verification_enabled) }
    end

    describe 'security_and_compliance_setting jsonb_column`s atrributes', feature_category: :compliance_management do
      it { is_expected.to allow_values([true, false]).for(:enforce_pipl_compliance) }

      describe 'secret_push_protection JSON schema properties', feature_category: :secret_detection do
        let(:base_settings) { setting.security_and_compliance_settings }
        let(:boolean_values) { [true, false] }

        %w[secret_push_protection_available secret_push_protection_enforced].each do |property|
          it "accepts boolean values for #{property}" do
            boolean_values.each do |value|
              setting.security_and_compliance_settings = base_settings.merge(property => value)
              expect(setting).to be_valid, "expected #{property}=#{value} to be valid"
            end
          end

          it "rejects non-boolean values for #{property}" do
            setting.security_and_compliance_settings = base_settings.merge(property => 'not_a_boolean')
            expect(setting).not_to be_valid
          end
        end
      end
    end

    describe 'security_mr_report_cache_lifetime_minutes', feature_category: :vulnerability_management do
      it { is_expected.to allow_value(10).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.to allow_value(30).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.to allow_value(60).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.to allow_value(nil).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.not_to allow_value(9).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.not_to allow_value(61).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.not_to allow_value(0).for(:security_mr_report_cache_lifetime_minutes) }
      it { is_expected.not_to allow_value(-1).for(:security_mr_report_cache_lifetime_minutes) }
    end

    describe 'security_scan_stale_after_days', feature_category: :vulnerability_management do
      it { is_expected.to allow_value(7).for(:security_scan_stale_after_days) }
      it { is_expected.to allow_value(30).for(:security_scan_stale_after_days) }
      it { is_expected.to allow_value(90).for(:security_scan_stale_after_days) }
      it { is_expected.to allow_value(nil).for(:security_scan_stale_after_days) }
      it { is_expected.not_to allow_value(6).for(:security_scan_stale_after_days) }
      it { is_expected.not_to allow_value(91).for(:security_scan_stale_after_days) }
      it { is_expected.not_to allow_value(0).for(:security_scan_stale_after_days) }
      it { is_expected.not_to allow_value(-1).for(:security_scan_stale_after_days) }
    end

    describe '#sdrs_jwt_signing_key' do
      let(:rsa_key) { OpenSSL::PKey::RSA.generate(2048) }
      let(:setting) { build(:application_setting) }

      it { is_expected.to allow_value(nil).for(:sdrs_jwt_signing_key) }
      it { is_expected.to allow_value(rsa_key.to_pem).for(:sdrs_jwt_signing_key) }

      it 'encrypts and decrypts the value' do
        setting.sdrs_jwt_signing_key = rsa_key.to_pem
        setting.save!

        # Verify encryption
        encrypted_value = described_class.connection.select_value(
          "SELECT sdrs_jwt_signing_key FROM application_settings WHERE id = #{setting.id}"
        )
        expect(encrypted_value).not_to include(rsa_key.to_pem)

        # Verify decryption
        setting.reload
        expect(setting.sdrs_jwt_signing_key).to eq(rsa_key.to_pem)
      end
    end

    describe 'security policy settings' do
      it 'validates security_approval_policies_limit' do
        is_expected.to validate_numericality_of(:security_approval_policies_limit)
                         .only_integer
                         .is_greater_than_or_equal_to(5)
                         .is_less_than_or_equal_to(::Security::ScanResultPolicy::POLICIES_LIMIT)
      end

      it 'validates scan_execution_policies_action_limit' do
        is_expected.to validate_numericality_of(:scan_execution_policies_action_limit)
                         .only_integer
                         .is_greater_than_or_equal_to(0)
                         .is_less_than_or_equal_to(20)
      end

      it 'validates scan_execution_policies_schedule_limit' do
        is_expected.to validate_numericality_of(:scan_execution_policies_schedule_limit)
                         .only_integer
                         .is_greater_than_or_equal_to(0)
                         .is_less_than_or_equal_to(20)
      end

      describe 'policy_store_experiment_enabled' do
        it { is_expected.not_to be_policy_store_experiment_enabled }
        it { is_expected.to allow_values(true, false).for(:policy_store_experiment_enabled) }

        it 'rejects non-boolean values' do
          setting.security_policies = setting.security_policies.merge('policy_store_experiment_enabled' => 'nope')

          expect(setting).not_to be_valid
        end

        it 'persists an enabled value' do
          setting.update!(policy_store_experiment_enabled: true)

          expect(setting.reload).to be_policy_store_experiment_enabled
        end
      end
    end

    describe 'dependency scanning limits', feature_category: :software_composition_analysis do
      where(:attribute) do
        %i[
          dependency_scanning_sbom_scan_api_upload_limit
          dependency_scanning_sbom_scan_api_download_limit
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).only_integer.is_greater_than_or_equal_to(0) }
        it { is_expected.not_to allow_value(nil).for(attribute) }
      end
    end

    describe 'identity_verification_settings' do
      %i[
        soft_phone_verification_transactions_daily_limit
        hard_phone_verification_transactions_daily_limit
        unverified_account_group_creation_limit
        dial_code_phone_verification_transactions_daily_limit
      ].each do |field|
        it_behaves_like 'validates jsonb integer field', field, :identity_verification_settings
      end

      describe 'dial_code_phone_verification_transactions_daily_limit_overrides' do
        where(:overrides, :valid) do
          {}                            | true
          { '1' => 20_000, '44' => 0 }  | true
          { '0' => 100 }                | false
          { '1000' => 100 }             | false
          { 'US' => 100 }               | false
          { '1' => -1 }                 | false
          { '1' => '100' }              | false
          []                            | false
        end

        with_them do
          it 'validates the dial code keys and limit values' do
            setting.dial_code_phone_verification_transactions_daily_limit_overrides = overrides
            setting.validate

            expect(setting.errors[:identity_verification_settings].empty?).to eq(valid)
          end
        end
      end

      %i[
        phone_verification_enabled
        ci_requires_identity_verification_on_free_plan
        telesign_intelligence_enabled
        credit_card_verification_enabled
        arkose_labs_enabled
        arkose_labs_data_exchange_enabled
      ].each do |field|
        it_behaves_like 'validates jsonb boolean field', field, :identity_verification_settings
      end
    end

    describe 'future_subscriptions', feature_category: :subscription_management do
      it { is_expected.to allow_value([{}]).for(:future_subscriptions) }
      it { is_expected.not_to allow_value({}).for(:future_subscriptions) }
      it { is_expected.not_to allow_value(nil).for(:future_subscriptions) }
    end

    describe 'required_instance', feature_category: :pipeline_composition do
      it { is_expected.to allow_value(nil).for(:required_instance_ci_template) }
      it { is_expected.not_to allow_value("").for(:required_instance_ci_template) }
      it { is_expected.not_to allow_value("  ").for(:required_instance_ci_template) }
      it { is_expected.to allow_value("template_name").for(:required_instance_ci_template) }
    end

    describe 'max_personal_access_token', feature_category: :user_management do
      context 'when extended lifetime is not selected' do
        before do
          stub_feature_flags(buffered_token_expiration_limit: false)
        end

        it 'validates max_personal_access_token_lifetime' do
          is_expected.to validate_numericality_of(:max_personal_access_token_lifetime)
            .only_integer.is_greater_than(0).is_less_than_or_equal_to(365).allow_nil
        end
      end

      context 'when extended lifetime is selected' do
        it 'validates max_personal_access_token_lifetime' do
          is_expected.to validate_numericality_of(:max_personal_access_token_lifetime)
            .only_integer.is_greater_than(0).is_less_than_or_equal_to(400).allow_nil
        end
      end
    end

    describe 'new_user_signups', feature_category: :onboarding do
      context 'when seat_control is user cap' do
        before do
          setting.update!(seat_control: described_class::SEAT_CONTROL_USER_CAP, new_user_signups_cap: 1)
        end

        it 'must be an integer' do
          setting.new_user_signups_cap = 1.5

          expect(setting).to be_invalid
          expect(setting.errors[:new_user_signups_cap]).to include('must be an integer')
        end

        it 'must be greater than 0' do
          setting.new_user_signups_cap = 0

          expect(setting).to be_invalid
          expect(setting.errors[:new_user_signups_cap]).to include('must be greater than 0')
        end

        it 'must not be empty' do
          setting.new_user_signups_cap = ""

          expect(setting).to be_invalid
          expect(setting.errors[:new_user_signups_cap]).to include('is not a number')
        end
      end

      context 'when seat_control is off' do
        before do
          setting.update!(seat_control: described_class::SEAT_CONTROL_OFF)
        end

        it 'can be nil' do
          setting.new_user_signups_cap = nil

          expect(setting).to be_valid
        end

        it 'can be an empty string' do
          setting.new_user_signups_cap = ""

          expect(setting).to be_valid
        end

        it 'must not be a number' do
          setting.new_user_signups_cap = 1

          expect(setting).to be_invalid
          expect(setting.errors[:new_user_signups_cap]).to include('must be blank')
        end
      end

      context 'when seat_control is block overages' do
        before do
          setting.update!(seat_control: described_class::SEAT_CONTROL_BLOCK_OVERAGES)
        end

        it 'can be nil' do
          setting.new_user_signups_cap = nil

          expect(setting).to be_valid
        end

        it 'can be an empty string' do
          setting.new_user_signups_cap = ""

          expect(setting).to be_valid
        end

        it 'must not be a number' do
          setting.new_user_signups_cap = 1

          expect(setting).to be_invalid
          expect(setting.errors[:new_user_signups_cap]).to include('must be blank')
        end
      end
    end

    describe 'user_seat_management', feature_category: :seat_cost_management do
      context 'for seat_control' do
        it 'allows update to user cap' do
          expect { setting.update!(seat_control: described_class::SEAT_CONTROL_USER_CAP, new_user_signups_cap: 1) }
            .to change { setting.seat_control }
              .from(described_class::SEAT_CONTROL_OFF).to(described_class::SEAT_CONTROL_USER_CAP)
        end

        it 'allows update to off' do
          setting.update!(seat_control: described_class::SEAT_CONTROL_USER_CAP, new_user_signups_cap: 1)

          expect { setting.update!(seat_control: described_class::SEAT_CONTROL_OFF, new_user_signups_cap: nil) }
            .to change { setting.seat_control }
              .from(described_class::SEAT_CONTROL_USER_CAP).to(described_class::SEAT_CONTROL_OFF)
        end

        it 'does not allow update to value > 2' do
          expect { setting.update!(seat_control: 3) }.to raise_error(
            ActiveRecord::RecordInvalid, "Validation failed: User seat management must be a valid json schema"
          )
        end

        it 'does not allow update to value < 0' do
          expect { setting.update!(seat_control: -1) }.to raise_error(
            ActiveRecord::RecordInvalid, "Validation failed: User seat management must be a valid json schema"
          )
        end
      end
    end

    describe 'git_two_factor', feature_category: :system_access do
      it 'validates git_two_factor_session_expiry' do
        is_expected.to validate_numericality_of(:git_two_factor_session_expiry)
          .only_integer.is_greater_than_or_equal_to(1).is_less_than_or_equal_to(10080)
      end

      it { is_expected.not_to allow_value(nil).for(:git_two_factor_session_expiry) }

      # TODO: test feature flag
      context 'when extended lifetime is selected' do
        it 'validates max_ssh_key_lifetime' do
          is_expected.to validate_numericality_of(:max_ssh_key_lifetime)
            .is_greater_than(0).is_less_than_or_equal_to(400).allow_nil
        end
      end

      context 'when extended lifetime is not selected' do
        before do
          stub_feature_flags(buffered_token_expiration_limit: false)
        end

        it 'validates max_ssh_key_lifetime' do
          is_expected.to validate_numericality_of(:max_ssh_key_lifetime)
            .is_greater_than(0).is_less_than_or_equal_to(365).allow_nil
        end
      end
    end

    describe 'namespace_storage_forks_cost_factor' do
      it 'validates namespace_storage_forks_cost_factor' do
        is_expected.to validate_numericality_of(:namespace_storage_forks_cost_factor)
          .is_greater_than_or_equal_to(0)
          .is_less_than_or_equal_to(1)
      end
    end

    describe 'dashboard', feature_category: :seat_cost_management do
      it { is_expected.to validate_numericality_of(:dashboard_limit).only_integer.is_greater_than_or_equal_to(0) }
    end

    describe 'when additional email text is enabled', feature_category: :user_profile do
      before do
        stub_licensed_features(email_additional_text: true)
      end

      it { is_expected.to allow_value("a" * setting.email_additional_text_character_limit).for(:email_additional_text) }

      it 'does not allow over text character limit' do
        is_expected.not_to allow_value("a" * (setting.email_additional_text_character_limit + 1))
          .for(:email_additional_text)
      end
    end

    describe 'when secret detection token revocation is enabled', feature_category: :secret_detection do
      before do
        stub_application_setting(secret_detection_token_revocation_enabled: true)
      end

      it { is_expected.to allow_value("http://test.com").for(:secret_detection_token_revocation_url) }
      it { is_expected.to allow_value("AKVD34#$%56").for(:secret_detection_token_revocation_token) }
      it { is_expected.to allow_value("http://test.com").for(:secret_detection_revocation_token_types_url) }
    end

    describe '#set_secret_push_protection_from_mode', feature_category: :secret_detection do
      using RSpec::Parameterized::TableSyntax

      where(:mode, :expected_available, :expected_enforced) do
        'disabled'  | false | false
        'available' | true  | false
        'enforced'  | true  | true
      end

      with_them do
        it 'sets the correct attributes from mode' do
          setting.secret_push_protection_mode = mode
          setting.valid?

          expect(setting.secret_push_protection_available).to eq(expected_available)
          expect(setting.secret_push_protection_enforced).to eq(expected_enforced)
        end
      end

      context 'when mode is not set' do
        it 'does not change the attributes' do
          setting.secret_push_protection_available = true
          setting.secret_push_protection_enforced = false
          setting.secret_push_protection_mode = nil
          setting.valid?

          expect(setting.secret_push_protection_available).to be(true)
          expect(setting.secret_push_protection_enforced).to be(false)
        end
      end
    end

    describe 'scheduling analyzer status updates on secret push protection changes',
      feature_category: :secret_detection do
      context 'when secret_push_protection_enforced changes' do
        it 'schedules the instance setting changed update worker' do
          expect(Security::AnalyzersStatus::ScheduleInstanceSettingChangedUpdateWorker)
            .to receive(:perform_async).with('secret_detection')

          setting.update!(secret_push_protection_enforced: !setting.secret_push_protection_enforced)
        end
      end

      context 'when secret_push_protection_available changes' do
        it 'schedules the instance setting changed update worker' do
          expect(Security::AnalyzersStatus::ScheduleInstanceSettingChangedUpdateWorker)
            .to receive(:perform_async).with('secret_detection')

          setting.update!(secret_push_protection_available: !setting.secret_push_protection_available)
        end
      end

      context 'when unrelated settings change' do
        it 'does not schedule the instance setting changed update worker' do
          expect(Security::AnalyzersStatus::ScheduleInstanceSettingChangedUpdateWorker)
            .not_to receive(:perform_async)

          setting.update!(enforce_pipl_compliance: !setting.enforce_pipl_compliance)
        end
      end
    end

    describe 'nats_settings', feature_category: :audit_events do
      it 'defaults use_nats_for_audit_streaming to false' do
        expect(setting.use_nats_for_audit_streaming).to be(false)
      end

      it 'allows use_nats_for_audit_streaming to be set to true' do
        setting.use_nats_for_audit_streaming = true

        expect(setting).to be_valid
        expect(setting.use_nats_for_audit_streaming).to be(true)
      end

      it 'rejects a non-boolean use_nats_for_audit_streaming' do
        setting.nats_settings = { 'use_nats_for_audit_streaming' => 'not-a-boolean' }

        expect(setting).not_to be_valid
        expect(setting.errors[:nats_settings]).to be_present
      end
    end

    describe 'when validating ci_telemetry_otel_endpoint', feature_category: :fleet_visibility do
      before do
        setting.ci_telemetry_otel_endpoint = ci_telemetry_otel_endpoint
      end

      context 'with valid HTTPS URL' do
        let(:ci_telemetry_otel_endpoint) { 'https://otel-collector.example.com/v1/traces' }

        it { is_expected.to be_valid }
      end

      context 'with valid HTTP URL' do
        let(:ci_telemetry_otel_endpoint) { 'http://otel-collector.internal:4318/v1/traces' }

        it { is_expected.to be_valid }
      end

      context 'with blank value' do
        let(:ci_telemetry_otel_endpoint) { '' }

        it { is_expected.to be_valid }
      end

      context 'with nil value' do
        let(:ci_telemetry_otel_endpoint) { nil }

        it { is_expected.to be_valid }
      end

      context 'with non-URL value' do
        let(:ci_telemetry_otel_endpoint) { 'not-a-url' }

        it { is_expected.not_to be_valid }
      end

      context 'with value exceeding maximum length' do
        let(:ci_telemetry_otel_endpoint) { "https://example.com/#{'a' * 1025}" }

        it { is_expected.not_to be_valid }
      end
    end

    describe '#normalize_ci_telemetry_otel_endpoint', feature_category: :fleet_visibility do
      before do
        setting.ci_telemetry_otel_endpoint = ci_telemetry_otel_endpoint
        setting.valid?
      end

      context 'with blank string' do
        let(:ci_telemetry_otel_endpoint) { '' }

        it { expect(setting.ci_telemetry_otel_endpoint).to be_nil }
      end

      context 'with whitespace-only string' do
        let(:ci_telemetry_otel_endpoint) { '   ' }

        it { expect(setting.ci_telemetry_otel_endpoint).to be_nil }
      end

      context 'with valid URL' do
        let(:ci_telemetry_otel_endpoint) { 'https://otel-collector.example.com/v1/traces' }

        it { expect(setting.ci_telemetry_otel_endpoint).to eq('https://otel-collector.example.com/v1/traces') }
      end

      context 'with nil value' do
        let(:ci_telemetry_otel_endpoint) { nil }

        it { expect(setting.ci_telemetry_otel_endpoint).to be_nil }
      end
    end

    describe 'when validating ci_job_telemetry_sampling_rate', feature_category: :fleet_visibility do
      using RSpec::Parameterized::TableSyntax

      where(:ci_job_telemetry_sampling_rate, :expected_valid) do
        0.0  | true
        0.5  | true
        1.0  | true
        nil  | true
        -0.1 | false
        1.1  | false
      end

      with_them do
        before do
          setting.ci_job_telemetry_sampling_rate = ci_job_telemetry_sampling_rate
        end

        it { expect(setting.valid?).to eq(expected_valid) }
      end
    end

    context 'when validating geo_node_allowed_ips', feature_category: :geo_replication do
      where(:allowed_ips, :is_valid) do
        "192.1.1.1"                   | true
        "192.1.1.0/24"                | true
        "192.1.1.0/24, 192.1.20.23"   | true
        "192.1.1.0/24, 192.23.0.0/16" | true
        "192.1.1.0/34"                | false
        "192.1.1.257"                 | false
        "192.1.1.257, 192.1.1.1"      | false
        "300.1.1.0/34"                | false
      end

      with_them do
        specify do
          setting.update_column(:geo_node_allowed_ips, allowed_ips)

          expect(setting.reload.valid?).to eq(is_valid)
        end
      end
    end

    context 'when validating globally_allowed_ips', feature_category: :geo_replication do
      where(:allowed_ips, :is_valid) do
        "192.1.1.1"                   | true
        "192.1.1.0/24"                | true
        "192.1.1.0/24, 192.1.20.23"   | true
        "192.1.1.0/24, 192.23.0.0/16" | true
        "192.1.1.0/34"                | false
        "192.1.1.257"                 | false
        "192.1.1.257, 192.1.1.1"      | false
        "300.1.1.0/34"                | false
      end

      with_them do
        specify do
          setting.update_column(:globally_allowed_ips, allowed_ips)

          expect(setting.reload.valid?).to eq(is_valid)
        end
      end
    end

    context 'for Sentry', feature_category: :scalability do
      context 'when Sentry is enabled' do
        before do
          setting.sentry_enabled = true
        end

        it { is_expected.to allow_value(false).for(:sentry_enabled) }
        it { is_expected.not_to allow_value(nil).for(:sentry_enabled) }

        it { is_expected.to allow_value('http://example.com').for(:sentry_dsn) }
        it { is_expected.not_to allow_value("http://#{'a' * 255}.com").for(:sentry_dsn) }
        it { is_expected.not_to allow_value('example').for(:sentry_dsn) }
        it { is_expected.not_to allow_value(nil).for(:sentry_dsn) }

        it { is_expected.to allow_value('http://example.com').for(:sentry_clientside_dsn) }
        it { is_expected.to allow_value(nil).for(:sentry_clientside_dsn) }
        it { is_expected.not_to allow_value('example').for(:sentry_clientside_dsn) }
        it { is_expected.not_to allow_value("http://#{'a' * 255}.com").for(:sentry_clientside_dsn) }

        it { is_expected.to allow_value('production').for(:sentry_environment) }
        it { is_expected.not_to allow_value(nil).for(:sentry_environment) }
        it { is_expected.not_to allow_value('a' * 256).for(:sentry_environment) }
      end

      context 'when Sentry is disabled' do
        before do
          setting.sentry_enabled = false
        end

        it { is_expected.not_to allow_value(nil).for(:sentry_enabled) }
        it { is_expected.to allow_value(nil).for(:sentry_dsn) }
        it { is_expected.to allow_value(nil).for(:sentry_clientside_dsn) }
        it { is_expected.to allow_value(nil).for(:sentry_environment) }
      end
    end

    describe 'git abuse rate limit validations', feature_category: :insider_threat do
      it 'validates max_number_of_repository_downloads' do
        is_expected.to validate_numericality_of(:max_number_of_repository_downloads)
        .is_greater_than_or_equal_to(0).is_less_than_or_equal_to(10_000)
      end

      it 'validates max_number_of_repository_downloads_within_time_period' do
        is_expected.to validate_numericality_of(:max_number_of_repository_downloads_within_time_period)
          .is_greater_than_or_equal_to(0).is_less_than_or_equal_to(10.days.to_i)
      end

      describe 'git_rate_limit_users_allowlist' do
        let_it_be(:user) { create(:user) }

        it { is_expected.to allow_value([]).for(:git_rate_limit_users_allowlist) }
        it { is_expected.to allow_value([user.username]).for(:git_rate_limit_users_allowlist) }
        it { is_expected.not_to allow_value(nil).for(:git_rate_limit_users_allowlist) }
        it { is_expected.not_to allow_value(['unknown_user']).for(:git_rate_limit_users_allowlist) }

        context 'when maximum length is exceeded' do
          it 'is not valid' do
            setting.git_rate_limit_users_allowlist = Array.new(101) { |i| "user#{i}" }

            expect(setting).not_to be_valid
            expect(setting.errors[:git_rate_limit_users_allowlist]).to include("exceeds maximum length (100 usernames)")
          end
        end

        context 'when attr is not changed' do
          before do
            setting.git_rate_limit_users_allowlist = [non_existing_record_id]
            setting.save!(validate: false)
          end

          it { is_expected.to be_valid }
        end
      end

      describe 'git_rate_limit_users_alertlist' do
        let_it_be(:user) { create(:user) }

        it { is_expected.to allow_value([]).for(:git_rate_limit_users_alertlist) }
        it { is_expected.to allow_value([user.id]).for(:git_rate_limit_users_alertlist) }
        it { is_expected.to allow_value(nil).for(:git_rate_limit_users_alertlist) }
        it { is_expected.not_to allow_value([non_existing_record_id]).for(:git_rate_limit_users_alertlist) }

        context 'when maximum length is exceeded' do
          it 'is not valid' do
            setting.git_rate_limit_users_alertlist = Array.new(101)

            expect(setting).not_to be_valid
            expect(setting.errors[:git_rate_limit_users_alertlist]).to include('exceeds maximum length (100 user ids)')
          end
        end

        context 'when attr is not changed' do
          before do
            setting.git_rate_limit_users_alertlist = [non_existing_record_id]
            setting.save!(validate: false)
          end

          it { is_expected.to be_valid }
        end

        context 'when empty' do
          let!(:active_admin) { create(:admin) }
          let!(:inactive_admin) { create(:admin, :deactivated) }

          it 'returns the user ids of the active admins' do
            expect(setting.git_rate_limit_users_alertlist).to contain_exactly(active_admin.id)
          end
        end

        context 'when not empty' do
          let(:alerted_user_ids) { [1, 3, 2] }

          before do
            setting.update_attribute(:git_rate_limit_users_alertlist, alerted_user_ids)
          end

          it 'returns the ordered set of user ids' do
            expect(setting.git_rate_limit_users_alertlist).to eq([1, 2, 3])
          end
        end
      end

      describe 'unique_project_download_limit_enabled' do
        context 'when max_number_of_repository_downloads is 0' do
          before do
            setting.max_number_of_repository_downloads = 0
            setting.max_number_of_repository_downloads_within_time_period = 300
            setting.save!
          end

          it 'allows project to be indexed' do
            expect(setting.unique_project_download_limit_enabled?).to be(false)
          end
        end

        context 'when max_number_of_repository_downloads_within_time_period is 0' do
          before do
            setting.max_number_of_repository_downloads = 1
            setting.max_number_of_repository_downloads_within_time_period = 0
            setting.save!
          end

          it 'allows project to be indexed' do
            expect(setting.unique_project_download_limit_enabled?).to be(false)
          end
        end

        context 'when neither are 0' do
          before do
            setting.max_number_of_repository_downloads = 1
            setting.max_number_of_repository_downloads_within_time_period = 300
            setting.save!
          end

          it 'allows project to be indexed' do
            expect(setting.unique_project_download_limit_enabled?).to be(true)
          end
        end
      end
    end

    describe 'when validating product analytics settings', feature_category: :product_analytics do
      context 'when product analytics is enabled' do
        before do
          setting.product_analytics_enabled = true
        end

        it { is_expected.to allow_value(false, '').for(:product_analytics_enabled) }

        it { is_expected.to allow_value('https://cube.gitlab.com', 'https://localhost:4000').for(:cube_api_base_url) }
        it { is_expected.not_to allow_value('invalid.host').for(:cube_api_base_url) }
        it { is_expected.to validate_presence_of(:cube_api_base_url) }
        it { is_expected.to validate_length_of(:cube_api_base_url).is_at_most(512) }

        it { is_expected.to allow_value('420d0e1b73b2ad4acd21c92e533be327').for(:cube_api_key) }
        it { is_expected.to validate_presence_of(:cube_api_key) }
        it { is_expected.to validate_length_of(:cube_api_key).is_at_most(255) }

        it { is_expected.to allow_value('https://collector.gitlab.com', 'http://localhost:8000').for(:product_analytics_data_collector_host) }
        it { is_expected.not_to allow_value('invalid.host').for(:product_analytics_data_collector_host) }
        it { is_expected.to validate_presence_of(:product_analytics_data_collector_host) }
        it { is_expected.to validate_length_of(:product_analytics_data_collector_host).is_at_most(255) }

        it { is_expected.to allow_value('https://configurator.gitlab.com', 'http://localhost:8000').for(:product_analytics_configurator_connection_string) }
        it { is_expected.not_to allow_value("invalid.host").for(:product_analytics_configurator_connection_string) }
        it { is_expected.to validate_presence_of(:product_analytics_configurator_connection_string) }
        it { is_expected.to validate_length_of(:product_analytics_configurator_connection_string).is_at_most(512) }

        it { is_expected.to allow_value('https://cube.gitlab.com').for(:cube_api_base_url) }
        it { is_expected.to allow_value('https://localhost:4000').for(:cube_api_base_url) }
        it { is_expected.not_to allow_value(nil).for(:cube_api_base_url) }
        it { is_expected.not_to allow_value("").for(:cube_api_base_url) }

        it { is_expected.not_to allow_value(nil).for(:product_analytics_configurator_connection_string) }
        it { is_expected.not_to allow_value("").for(:product_analytics_configurator_connection_string) }
      end

      context 'when product analytics is disabled' do
        before do
          setting.product_analytics_enabled = false
        end

        it { is_expected.to allow_value(nil).for(:cube_api_base_url) }
        it { is_expected.to allow_value(nil).for(:cube_api_key) }
        it { is_expected.to allow_value(nil).for(:product_analytics_data_collector_host) }
        it { is_expected.to allow_value(nil).for(:product_analytics_configurator_connection_string) }
      end
    end

    describe 'package_metadata_purl_types', feature_category: :software_composition_analysis do
      it { is_expected.to allow_value(0).for(:package_metadata_purl_types) }
      it { is_expected.to allow_value(1).for(:package_metadata_purl_types) }
      it { is_expected.to allow_value(Enums::Sbom::PURL_TYPES.values.last).for(:package_metadata_purl_types) }
      it { is_expected.not_to allow_value(Enums::Sbom::PURL_TYPES.values.last + 1).for(:package_metadata_purl_types) }
    end

    describe 'import_sources', feature_category: :importers do
      before do
        stub_licensed_features(custom_project_templates: true)
      end

      it { is_expected.to allow_value(['gitlab_custom_project_template']).for(:import_sources) }
    end

    context "for unconfirmed user deletion", feature_category: :user_management do
      context 'when email confirmation is set to hard' do
        before do
          stub_application_setting_enum('email_confirmation_setting', 'hard')
        end

        it { is_expected.to validate_numericality_of(:unconfirmed_users_delete_after_days).is_greater_than(0) }
      end

      context 'when email confirmation is set to soft' do
        let(:allow_unconfirmed_access_for) { 3 }

        before do
          stub_application_setting_enum('email_confirmation_setting', 'soft')
          allow(Devise).to receive(:allow_unconfirmed_access_for).and_return(allow_unconfirmed_access_for.days)
        end

        it 'validates unconfirmed_users_delete_after_days' do
          is_expected.to validate_numericality_of(:unconfirmed_users_delete_after_days)
            .is_greater_than(allow_unconfirmed_access_for)
        end
      end

      context 'when email confirmation is is off' do
        before do
          stub_application_setting_enum('email_confirmation_setting', 'off')
        end

        it { is_expected.to allow_value(false).for(:delete_unconfirmed_users) }
        it { is_expected.not_to allow_value(true).for(:delete_unconfirmed_users) }
      end
    end

    describe 'integrations settings', feature_category: :not_owned do
      it { is_expected.to allow_values(%w[jira jenkins beyond_identity]).for(:allowed_integrations) }
      it { is_expected.not_to allow_values(['unknown_integration']).for(:allowed_integrations) }

      context 'when allowed_integrations has not changed' do
        before do
          setting.allowed_integrations = ['unknown_integration']
          setting.save!(validate: false)
          setting.reset
        end

        it 'allows unknown integrations' do
          is_expected.to be_valid
          expect(setting.allowed_integrations).to eq(['unknown_integration'])
        end
      end

      context 'when application settings do not allow all integrations' do
        before do
          stub_application_setting(allow_all_integrations: false)
          stub_licensed_features(integrations_allow_list: true)
        end

        it 'allows setting a new allowed integration' do
          setting.allowed_integrations = ['asana']
          expect(setting).to be_valid
        end
      end
    end

    context 'for non-null integer attributes starting from 0' do
      where(:attribute) do
        %i[
          audit_events_api_limit
          project_audit_events_api_limit
          group_audit_events_api_limit
          virtual_registries_endpoints_api_limit
          epic_move_list_limit
          preview_billable_user_change_limit
          insights_query_limit
          issues_analytics_limit
          dast_configuration_show_limit
          scanned_resources_artifacts_count_limit
          scanned_resources_artifacts_size_limit_megabytes
          scanned_resources_csv_download_limit
          scanned_resources_pipelines_query_limit
          vulnerability_bulk_dismiss_per_minute_limit
          vulnerability_bulk_dismiss_per_hour_limit
          merge_train_removal_limit_per_user
          orbit_query_limit
          orbit_indexing_status_limit
          orbit_item_counts_limit
          subscription_usage_per_minute_limit
          subscription_usage_per_hour_limit
          subscription_usage_per_day_limit
          budget_cap_update_per_minute_limit
          budget_cap_update_per_hour_limit
          budget_cap_update_per_day_limit
          subscriptions_payment_form_per_hour_limit
          subscriptions_validate_payment_method_per_hour_limit
          credits_usage_per_minute_limit
          credits_usage_per_hour_limit
          credits_usage_per_day_limit
          ci_minutes_usage_projects_per_minute_limit
          ci_minutes_usage_projects_per_hour_limit
          trial_create_limit
          hand_raise_lead_create_limit
          user_add_on_assignment_bulk_create_limit
          billed_users_scan_per_minute_limit
          billed_users_scan_per_hour_limit
          billed_users_scan_per_day_limit
          seat_usage_export_limit
          third_party_agents_direct_access_limit
        ]
      end

      with_them do
        it { is_expected.to validate_numericality_of(attribute).only_integer.is_greater_than_or_equal_to(0) }
        it { is_expected.not_to allow_value(nil).for(attribute) }
      end
    end

    describe 'built_in_project_templates_enabled_immutable_on_saas', feature_category: :source_code_management do
      context 'when on GitLab.com', :saas_gitlab_com_subscriptions, :aggregate_failures do
        it 'prevents updating built_in_project_templates_enabled' do
          setting.update_columns(built_in_project_templates_enabled: true)
          setting.built_in_project_templates_enabled = false

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include(
            'Built-in project templates enabled cannot be modified on GitLab.com'
          )
        end

        it 'prevents updating lock_built_in_project_templates_enabled' do
          setting.update_columns(lock_built_in_project_templates_enabled: false)
          setting.lock_built_in_project_templates_enabled = true

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include(
            'Built-in project templates enabled cannot be modified on GitLab.com'
          )
        end
      end

      context 'when not on GitLab.com' do
        it 'allows updating built_in_project_templates_enabled' do
          setting.built_in_project_templates_enabled = false

          expect(setting).to be_valid
        end

        it 'allows updating lock_built_in_project_templates_enabled' do
          setting.lock_built_in_project_templates_enabled = true

          expect(setting).to be_valid
        end
      end
    end

    describe 'orbit_rate_limit_allowlist', feature_category: :knowledge_graph do
      it { is_expected.to allow_value(Array.new(100) { |i| "user#{i}" }).for(:orbit_rate_limit_allowlist) }
      it { is_expected.not_to allow_value(Array.new(101) { |i| "user#{i}" }).for(:orbit_rate_limit_allowlist) }
      it { is_expected.not_to allow_value(nil).for(:orbit_rate_limit_allowlist) }
    end

    describe 'ci_cd_catalog_projects_allowlist', feature_category: :pipeline_composition do
      it { is_expected.to allow_value([]).for(:ci_cd_catalog_projects_allowlist) }
      it { is_expected.to allow_value(['gitlab-org/project']).for(:ci_cd_catalog_projects_allowlist) }
      it { is_expected.to allow_value(['gitlab-org/.*']).for(:ci_cd_catalog_projects_allowlist) }
      it { is_expected.to allow_value(['project'] * 1000).for(:ci_cd_catalog_projects_allowlist) }
      it { is_expected.not_to allow_value(['project'] * 1001).for(:ci_cd_catalog_projects_allowlist) }
    end

    describe 'display_gitlab_credits_user_data' do
      it 'defaults to true for new records' do
        new_setting = build(:application_setting)

        expect(new_setting.display_gitlab_credits_user_data).to be true
      end
    end
  end
end
