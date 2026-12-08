# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :shared do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- application settings specs mutate instance AI settings stored on the default organization

  subject(:setting) { described_class.create_from_defaults }

  describe 'AI infrastructure setting validations' do
    it { is_expected.to validate_length_of(:ai_gateway_url).is_at_most(2048).allow_nil }
    it { is_expected.to validate_length_of(:duo_agent_platform_service_url).is_at_most(2048).allow_nil }

    it 'validates ai_gateway_timeout_seconds is between 60 and 600' do
      expect(setting).to validate_numericality_of(:ai_gateway_timeout_seconds)
        .is_greater_than_or_equal_to(60)
        .is_less_than_or_equal_to(600)
    end

    it { is_expected.to allow_value(nil).for(:ai_gateway_timeout_seconds) }
  end

  describe 'duo_workflow_oauth_application_id' do
    # Cells other than the legacy cell allocate IDs above the 4-byte integer range.
    it 'stores a value above the 4-byte integer range via the typed setter' do
      setting.update!(duo_workflow_oauth_application_id: 1_000_000_000_037)

      expect(setting.reload.duo_workflow_oauth_application_id).to eq(1_000_000_000_037)
    end

    it 'stores a value above the 4-byte integer range via the duo_workflow hash' do
      setting.update!(duo_workflow: { duo_workflow_oauth_application_id: 1_000_000_000_037 })

      expect(setting.reload.duo_workflow_oauth_application_id).to eq(1_000_000_000_037)
    end
  end

  describe 'validations' do
    describe 'when validating duo_chat settings' do
      it 'allows valid duo_chat_expiration_column' do
        setting.duo_chat_expiration_column = 'last_updated_at'
        expect(setting).to be_valid
      end

      it 'disallows invalid duo_chat_expiration_column' do
        setting.duo_chat_expiration_column = 'invalid_column'
        expect(setting).not_to be_valid
        expect(setting.errors.where(:duo_chat_expiration_column, :inclusion).present?).to be(true)
      end

      it 'uses the default value from jsonb_accessor' do
        expect(setting.duo_chat_expiration_column).to eq('last_updated_at')
      end
    end

    describe 'when validating duo_workflow' do
      # duo_workflow_oauth_application_id has no jsonb_accessor default, so GET
      # serialises it as null and a replayed PUT must not be rejected.
      it 'keeps the schema valid when duo_workflow_oauth_application_id is nil' do
        setting.duo_workflow_oauth_application_id = nil

        expect(setting).to be_valid
        expect(setting.duo_workflow).to include('duo_workflow_oauth_application_id' => nil)
      end
    end

    describe 'when validating duo_workflows_default_image_registry' do
      it 'allows valid hostnames' do
        setting.duo_workflows_default_image_registry = 'registry.example.com'
        expect(setting).to be_valid
      end

      it 'allows hostnames with hyphens' do
        setting.duo_workflows_default_image_registry = 'my-registry.example.com'
        expect(setting).to be_valid
      end

      it 'allows hostnames with hyphens and port numbers' do
        setting.duo_workflows_default_image_registry = 'my-registry.example.com:5000'
        expect(setting).to be_valid
      end

      it 'allows hostnames with port numbers' do
        setting.duo_workflows_default_image_registry = 'registry.example.com:5000'
        expect(setting).to be_valid
      end

      it 'allows blank values' do
        setting.duo_workflows_default_image_registry = ''
        expect(setting).to be_valid
      end

      it 'allows nil values' do
        setting.duo_workflows_default_image_registry = nil
        expect(setting).to be_valid
      end

      it 'allows full image path' do
        setting.duo_workflows_default_image_registry = 'registry.example.com/namespace/image'
        expect(setting).to be_valid
      end

      it 'allows full image path with tag' do
        setting.duo_workflows_default_image_registry = 'registry.example.com/namespace/image:v1.0.0'
        expect(setting).to be_valid
      end

      it 'allows hostname with port, full image path, and tag' do
        setting.duo_workflows_default_image_registry =
          'registry.gitlab.com/gitlab-org/duo-workflow/default-docker-image/workflow-generic-image:v0.0.5'
        expect(setting).to be_valid
      end

      it 'allows digest pinning' do
        setting.duo_workflows_default_image_registry =
          'registry.example.com/myimage@sha256:a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2'
        expect(setting).to be_valid
      end

      it 'allows port + path + digest' do
        setting.duo_workflows_default_image_registry =
          'registry.example.com:5000/org/image@sha256:a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2'
        expect(setting).to be_valid
      end

      it 'allows a registry path prefix ending in a slash' do
        setting.duo_workflows_default_image_registry = 'harbor.example.com:5000/proxygitlab/'
        expect(setting).to be_valid
      end

      it 'disallows a trailing slash after a tag' do
        setting.duo_workflows_default_image_registry = 'registry.example.com/org/image:v1.0/'
        expect(setting).not_to be_valid
      end

      it 'disallows empty path segments' do
        setting.duo_workflows_default_image_registry = 'harbor.example.com/proxygitlab//'
        expect(setting).not_to be_valid
      end

      it 'disallows invalid hostnames' do
        setting.duo_workflows_default_image_registry = 'https://registry.example.com'
        expect(setting).not_to be_valid
        expect(setting.errors[:duo_workflows_default_image_registry]).to be_present
      end

      it 'disallows values exceeding maximum length' do
        setting.duo_workflows_default_image_registry = 'a' * 513
        expect(setting).not_to be_valid
        expect(setting.errors[:duo_workflows_default_image_registry]).to be_present
      end
    end

    describe '#normalize_duo_workflows_default_image_registry' do
      it 'normalizes blank string to nil' do
        setting.duo_workflows_default_image_registry = ''
        setting.valid?

        expect(setting.duo_workflows_default_image_registry).to be_nil
      end

      it 'normalizes whitespace-only string to nil' do
        setting.duo_workflows_default_image_registry = '   '
        setting.valid?

        expect(setting.duo_workflows_default_image_registry).to be_nil
      end

      it 'does not change valid values' do
        setting.duo_workflows_default_image_registry = 'registry.example.com'
        setting.valid?

        expect(setting.duo_workflows_default_image_registry).to eq('registry.example.com')
      end

      it 'does not change nil values' do
        setting.duo_workflows_default_image_registry = nil
        setting.valid?

        expect(setting.duo_workflows_default_image_registry).to be_nil
      end
    end

    describe '#duo_availability' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_features_enabled, :lock_duo_features_enabled, :expectation) do
        true  | true  | :always_on
        true  | false | :default_on
        false | false | :default_off
        false | true  | :never_on
      end

      with_them do
        before do
          setting.duo_features_enabled = duo_features_enabled
          setting.lock_duo_features_enabled = lock_duo_features_enabled
        end

        it 'returns the expected response' do
          expect(setting.duo_availability).to eq(expectation)
        end
      end
    end

    describe '#duo_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_availability, :duo_features_enabled_expectation, :lock_duo_features_enabled_expectation) do
        "always_on"   | true  | true
        "default_on"  | true  | false
        "default_off" | false | false
        "never_on"    | false | true
      end

      with_them do
        before do
          setting.duo_availability = duo_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_features_enabled).to be duo_features_enabled_expectation
          expect(setting.lock_duo_features_enabled).to be lock_duo_features_enabled_expectation
        end
      end

      context 'when value is "never_on"' do
        it 'disables instance level AI and beta features' do
          setting.duo_availability = "never_on"

          expect(setting.instance_level_ai_beta_features_enabled).to be false
        end
      end
    end

    describe '#duo_never_on?' do
      it 'returns true when duo_availability is "never_on"' do
        setting.duo_availability = "never_on"
        expect(setting.duo_never_on?).to be true
      end

      it 'returns false when duo_availability is "default_on"' do
        setting.duo_availability = "default_on"
        expect(setting.duo_never_on?).to be false
      end

      it 'returns false when duo_availability is "default_off"' do
        setting.duo_availability = "default_off"
        expect(setting.duo_never_on?).to be false
      end
    end

    describe '#duo_remote_flows_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_remote_flows_availability, :duo_remote_flows_enabled_expectation,
        :lock_duo_remote_flows_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_remote_flows_availability = duo_remote_flows_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_remote_flows_enabled).to be duo_remote_flows_enabled_expectation
          expect(setting.lock_duo_remote_flows_enabled).to be lock_duo_remote_flows_enabled_expectation
        end
      end
    end

    describe '#duo_foundational_flows_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_foundational_flows_availability, :duo_foundational_flows_enabled_expectation,
        :lock_duo_foundational_flows_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_foundational_flows_availability = duo_foundational_flows_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_foundational_flows_enabled).to be duo_foundational_flows_enabled_expectation
          expect(setting.lock_duo_foundational_flows_enabled).to be lock_duo_foundational_flows_enabled_expectation
        end
      end
    end

    describe '#duo_scheduled_automations_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_scheduled_automations_availability, :duo_scheduled_triggers_enabled_expectation,
        :lock_duo_scheduled_triggers_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_scheduled_automations_availability = duo_scheduled_automations_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_scheduled_triggers_enabled).to be duo_scheduled_triggers_enabled_expectation
          expect(setting.lock_duo_scheduled_triggers_enabled).to be lock_duo_scheduled_triggers_enabled_expectation
        end

        it 'reads back through the availability getter' do
          expect(setting.duo_scheduled_automations_availability).to be duo_scheduled_triggers_enabled_expectation
        end
      end
    end

    describe '#duo_scheduled_automations_enabled=' do
      it 'writes and reads back through the duo_scheduled_triggers_enabled column' do
        setting.duo_scheduled_automations_enabled = false

        expect(setting.duo_scheduled_triggers_enabled).to be false
        expect(setting.duo_scheduled_automations_enabled).to be false
      end
    end

    describe '#lock_duo_scheduled_automations_enabled=' do
      it 'writes and reads back through the lock_duo_scheduled_triggers_enabled column' do
        setting.lock_duo_scheduled_automations_enabled = true

        expect(setting.lock_duo_scheduled_triggers_enabled).to be true
        expect(setting.lock_duo_scheduled_automations_enabled).to be true
      end
    end

    describe '#duo_code_suggestions_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_code_suggestions_availability, :duo_code_suggestions_enabled_expectation,
        :lock_duo_code_suggestions_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_code_suggestions_availability = duo_code_suggestions_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_code_suggestions_enabled).to be duo_code_suggestions_enabled_expectation
          expect(setting.lock_duo_code_suggestions_enabled).to be lock_duo_code_suggestions_enabled_expectation
        end

        it 'reads back through the availability getter' do
          expect(setting.duo_code_suggestions_availability).to be duo_code_suggestions_enabled_expectation
        end
      end
    end

    describe 'lock_duo_code_suggestions_enabled on validation' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_code_suggestions_enabled, :lock_duo_code_suggestions_enabled, :lock_after_validation) do
        true  | false | false
        true  | true  | true
        false | true  | true
        false | false | true
      end

      with_them do
        it 'locks the setting when Code Suggestions is off' do
          setting.assign_attributes(
            duo_code_suggestions_enabled: duo_code_suggestions_enabled,
            lock_duo_code_suggestions_enabled: lock_duo_code_suggestions_enabled
          )

          setting.valid?

          expect(setting.lock_duo_code_suggestions_enabled).to be lock_after_validation
        end
      end

      context 'when Code Suggestions is turned on again' do
        before do
          setting.update!(duo_code_suggestions_enabled: false)
        end

        it 'clears the lock' do
          setting.update!(duo_code_suggestions_enabled: true)

          expect(setting.reload.lock_duo_code_suggestions_enabled).to be(false)
        end

        it 'keeps a lock that the same change sets' do
          setting.update!(duo_code_suggestions_enabled: true, lock_duo_code_suggestions_enabled: true)

          expect(setting.reload.lock_duo_code_suggestions_enabled).to be(true)
        end
      end
    end

    describe '#duo_custom_agents_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_custom_agents_availability, :duo_custom_agents_enabled_expectation,
        :lock_duo_custom_agents_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_custom_agents_availability = duo_custom_agents_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_custom_agents_enabled).to be duo_custom_agents_enabled_expectation
          expect(setting.lock_duo_custom_agents_enabled).to be lock_duo_custom_agents_enabled_expectation
        end
      end
    end

    describe '#duo_custom_flows_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_custom_flows_availability, :duo_custom_flows_enabled_expectation,
        :lock_duo_custom_flows_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        before do
          setting.duo_custom_flows_availability = duo_custom_flows_availability
        end

        it 'returns the expected response' do
          expect(setting.duo_custom_flows_enabled).to be duo_custom_flows_enabled_expectation
          expect(setting.lock_duo_custom_flows_enabled).to be lock_duo_custom_flows_enabled_expectation
        end
      end
    end

    describe '#duo_external_agents_availability=' do
      using RSpec::Parameterized::TableSyntax

      where(:duo_external_agents_availability, :duo_external_agents_enabled_expectation,
        :lock_duo_external_agents_enabled_expectation) do
        true  | true  | false
        false | false | true
      end

      with_them do
        it 'sets duo_external_agents_enabled and lock_duo_external_agents_enabled' do
          setting.duo_external_agents_availability = duo_external_agents_availability

          expect(setting.duo_external_agents_enabled).to be duo_external_agents_enabled_expectation
          expect(setting.lock_duo_external_agents_enabled).to be lock_duo_external_agents_enabled_expectation
        end
      end
    end

    it_behaves_like 'tool_approval_for_session_availability setter'
    it_behaves_like 'tool_approval_for_session_availability getter'

    it_behaves_like 'duo_auto_mode_availability setter'
    it_behaves_like 'duo_auto_mode_availability getter'

    it 'defaults auto mode to on by default', :aggregate_failures do
      expect(setting.duo_auto_mode_enabled).to be true
      expect(setting.lock_duo_auto_mode_enabled).to be false
      expect(setting.duo_auto_mode_availability).to eq :default_on
    end

    describe '#enabled_expanded_logging' do
      it "aliases enabled_instance_verbose_ai_logs" do
        setting.enabled_instance_verbose_ai_logs = false

        expect { setting.enabled_expanded_logging = true }
          .to change { setting.enabled_instance_verbose_ai_logs }
          .from(false).to(true)
      end
    end

    describe '#foundational_agents_default_enabled' do
      it "updates the default organization Ai::Setting record" do
        ::Ai::Setting.for_organization(default_organization).update!(foundational_agents_default_enabled: false)

        expect { setting.foundational_agents_default_enabled = true }
          .to change { ::Ai::Setting.for_organization(default_organization).foundational_agents_default_enabled }
                .from(false).to(true)
      end
    end

    describe '#foundational_agents_statuses, #foundational_agents_statuses=' do
      include_context 'with mocked Foundational Chat Agents'

      let_it_be(:default_organization) { create(:organization) }
      let(:organization) { default_organization }

      before do
        allow(::Organizations::Organization).to receive(:default_organization).and_return(organization)
      end

      it "fetches values from ::Ai::Settings.instance" do
        default_organization.foundational_agents_statuses = [{ reference: foundational_chat_agent_1_ref,
                                                               enabled: false }]

        expect(setting.reload.foundational_agents_statuses).to include(
          hash_including(
            reference: foundational_chat_agent_1_ref, enabled: false),
          hash_including(
            reference: foundational_chat_agent_2_ref, enabled: nil)
        )

        expect(setting.reload.foundational_agents_statuses).to include(
          hash_including(reference: foundational_chat_agent_1_ref, enabled: false),
          hash_including(reference: foundational_chat_agent_2_ref, enabled: nil)
        )
      end

      context 'when default organization is nil' do
        let(:organization) { nil }

        it 'is an error' do
          expect do
            setting.foundational_agents_statuses
          end.to raise_error(RuntimeError, "Default organization not found")

          expect do
            setting.foundational_agents_statuses = []
          end.to raise_error(RuntimeError, "Default organization not found")
        end
      end
    end

    describe '#duo_namespace_access_rules' do
      let_it_be(:namespace_a) { create(:group) }
      let_it_be(:namespace_b) { create(:group) }

      context 'when rules exist' do
        before do
          create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace_id: namespace_a.id)
          create(:ai_instance_accessible_entity_rules, :duo_agent_platform, through_namespace_id: namespace_a.id)
          create(:ai_instance_accessible_entity_rules, :duo_agent_platform, through_namespace_id: namespace_b.id)
        end

        it 'returns rules' do
          result = setting.duo_namespace_access_rules

          expect(result.keys).to contain_exactly(namespace_a.id, namespace_b.id)
          expect(result[namespace_a.id].map(&:accessible_entity)).to contain_exactly(
            'duo_classic', 'duo_agent_platform'
          )
          expect(result[namespace_b.id].map(&:accessible_entity)).to contain_exactly('duo_agent_platform')
        end
      end

      context 'when no rules exist' do
        it 'is empty' do
          expect(setting.duo_namespace_access_rules).to be_empty
        end
      end
    end

    describe 'code_creation settings', feature_category: :code_suggestions do
      describe 'model_prompt_cache_enabled' do
        it { is_expected.to allow_value(true).for(:model_prompt_cache_enabled) }
        it { is_expected.to allow_value(false).for(:model_prompt_cache_enabled) }

        context 'when value is invalid' do
          it 'shows a validation error for nil' do
            setting.model_prompt_cache_enabled = nil
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end

          it 'shows a validation error for empty string' do
            setting.model_prompt_cache_enabled = ''
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end
        end
      end

      describe 'lock_model_prompt_cache_enabled' do
        let_it_be(:parent_group) { create(:group) }
        let_it_be_with_reload(:project) { create(:project, group: parent_group) }

        it { is_expected.to allow_value(true).for(:lock_model_prompt_cache_enabled) }
        it { is_expected.to allow_value(false).for(:lock_model_prompt_cache_enabled) }

        context 'when value is invalid' do
          it 'shows a validation error for nil' do
            setting.lock_model_prompt_cache_enabled = nil
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end

          it 'shows a validation error for empty string' do
            setting.lock_model_prompt_cache_enabled = ''
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end
        end

        context 'when lock_model_prompt_cache_enabled is set to true' do
          before do
            project.project_setting.update!(model_prompt_cache_enabled: false)
            setting.update!(model_prompt_cache_enabled: false)
            setting.update!(lock_model_prompt_cache_enabled: true)

            allow(Gitlab::CurrentSettings).to receive_messages(
              lock_model_prompt_cache_enabled: true,
              model_prompt_cache_enabled: false
            )
          end

          it 'prevents child records from changing locked values with validation error' do
            ps = project.project_setting

            expect(ps.model_prompt_cache_enabled_locked_by_application_setting?).to be_truthy
            expect(ps.model_prompt_cache_enabled_locked?).to be_truthy

            ps.model_prompt_cache_enabled = true

            # Should prevent save
            expect(ps.save).to be_falsey
            expect(ps.errors.full_messages).to include(match(/Model prompt cache enabled cannot be changed/))
          end

          it 'ensures child records inherit the locked value' do
            ps = project.project_setting

            expect(ps.model_prompt_cache_enabled_locked?).to be_truthy
          end
        end

        context 'when lock_model_prompt_cache_enabled is set to false' do
          before do
            setting.update!(lock_model_prompt_cache_enabled: false)
            allow(Gitlab::CurrentSettings).to receive(:lock_model_prompt_cache_enabled).and_return(false)
          end

          it 'allows child records to change the value' do
            ps = project.project_setting

            ps.model_prompt_cache_enabled = true

            expect(ps.save).to be_truthy
            expect(ps.reload.model_prompt_cache_enabled).to be(true)
          end
        end
      end

      describe 'disabled_direct_code_suggestions' do
        it { is_expected.to allow_value(true).for(:disabled_direct_code_suggestions) }
        it { is_expected.to allow_value(false).for(:disabled_direct_code_suggestions) }

        context 'when value is invalid' do
          it 'shows a validation error for nil' do
            setting.disabled_direct_code_suggestions = nil
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end

          it 'shows a validation error for empty string' do
            setting.disabled_direct_code_suggestions = ''
            expect(setting).not_to be_valid
            expect(setting.errors[:code_creation]).to be_present
          end
        end
      end
    end

    describe 'instance_level_ai_beta_features_enabled', feature_category: :plan_provisioning do
      it { is_expected.to allow_values([true, false]).for(:instance_level_ai_beta_features_enabled) }
      it { is_expected.not_to allow_value(nil).for(:instance_level_ai_beta_features_enabled) }
    end

    describe 'auto_duo_code_review_enabled validations' do
      it { is_expected.to allow_value(true).for(:auto_duo_code_review_enabled) }
      it { is_expected.to allow_value(false).for(:auto_duo_code_review_enabled) }
      it { is_expected.not_to allow_value(nil).for(:auto_duo_code_review_enabled) }
    end

    describe 'duo_code_review_depth_allowed validations' do
      it { is_expected.to allow_value(true).for(:duo_code_review_depth_allowed) }
      it { is_expected.to allow_value(false).for(:duo_code_review_depth_allowed) }
      it { is_expected.not_to allow_value(nil).for(:duo_code_review_depth_allowed) }
    end

    describe 'duo_code_review_default_depth validations' do
      it { is_expected.not_to allow_value(nil).for(:duo_code_review_default_depth) }
      it { is_expected.to allow_value('lite').for(:duo_code_review_default_depth) }
      it { is_expected.to allow_value('standard').for(:duo_code_review_default_depth) }
      it { is_expected.not_to allow_value('extreme').for(:duo_code_review_default_depth) }

      it 'resets Standard to Lite when standard reviews are not allowed' do
        setting.assign_attributes(duo_code_review_default_depth: 'standard', duo_code_review_depth_allowed: false)

        expect(setting).to be_valid
        expect(setting.duo_code_review_default_depth).to eq('lite')
      end

      it 'keeps Standard when standard reviews are allowed' do
        setting.assign_attributes(duo_code_review_default_depth: 'standard', duo_code_review_depth_allowed: true)

        expect(setting).to be_valid
        expect(setting.duo_code_review_default_depth).to eq('standard')
      end
    end

    describe 'auto_duo_code_review_on_push_enabled validations' do
      it { is_expected.to allow_value(true).for(:auto_duo_code_review_on_push_enabled) }
      it { is_expected.to allow_value(false).for(:auto_duo_code_review_on_push_enabled) }
      it { is_expected.not_to allow_value(nil).for(:auto_duo_code_review_on_push_enabled) }
    end

    describe 'duo_remote_flows_enabled validations' do
      it { is_expected.to allow_value(true).for(:duo_remote_flows_enabled) }
      it { is_expected.to allow_value(false).for(:duo_remote_flows_enabled) }
      it { is_expected.not_to allow_value(nil).for(:duo_remote_flows_enabled) }
    end

    describe 'duo_scheduled_triggers_enabled validations' do
      it { is_expected.to allow_value(true).for(:duo_scheduled_triggers_enabled) }
      it { is_expected.to allow_value(false).for(:duo_scheduled_triggers_enabled) }
      it { is_expected.not_to allow_value(nil).for(:duo_scheduled_triggers_enabled) }
    end

    describe 'duo_custom_agents_enabled validations' do
      it { is_expected.to allow_value(true).for(:duo_custom_agents_enabled) }
      it { is_expected.to allow_value(false).for(:duo_custom_agents_enabled) }

      context 'when value is invalid' do
        it 'shows a validation error for nil' do
          setting.duo_custom_agents_enabled = nil
          expect(setting).not_to be_valid
          expect(setting.errors[:duo_settings]).to be_present
        end
      end
    end

    describe 'duo_custom_flows_enabled validations' do
      it { is_expected.to allow_value(true).for(:duo_custom_flows_enabled) }
      it { is_expected.to allow_value(false).for(:duo_custom_flows_enabled) }

      context 'when value is invalid' do
        it 'shows a validation error for nil' do
          setting.duo_custom_flows_enabled = nil
          expect(setting).not_to be_valid
          expect(setting.errors[:duo_settings]).to be_present
        end
      end
    end

    describe 'duo_external_agents_enabled validations' do
      it { is_expected.to allow_value(true).for(:duo_external_agents_enabled) }
      it { is_expected.to allow_value(false).for(:duo_external_agents_enabled) }

      it 'shows a validation error for nil' do
        setting.duo_external_agents_enabled = nil
        expect(setting).not_to be_valid
        expect(setting.errors[:duo_settings]).to be_present
      end
    end

    describe 'auto_model_routing_enabled' do
      it 'is nil and not stored in duo_settings by default' do
        expect(setting.auto_model_routing_enabled).to be_nil
        expect(setting.duo_settings).not_to have_key('auto_model_routing_enabled')
      end

      it 'is not stored when an unrelated attribute is saved while unset' do
        setting.update!(instance_level_ai_beta_features_enabled: true)

        expect(setting.reload.duo_settings).not_to have_key('auto_model_routing_enabled')
      end

      it 'accepts only boolean values once set' do
        setting.update!(auto_model_routing_enabled: true)
        expect(setting).to be_valid

        setting.update!(auto_model_routing_enabled: false)
        expect(setting).to be_valid

        setting.auto_model_routing_enabled = nil
        expect(setting).to be_invalid
      end
    end

    describe 'ai_agent_governance_enforcement validations' do
      where(:value) { [0, 1, 2] }

      with_them do
        it 'accepts each mode' do
          setting.ai_agent_governance_enforcement = value

          expect(setting).to be_valid
          expect(setting.errors[:duo_settings]).to be_empty
        end
      end

      it 'shows a validation error for an unknown mode' do
        setting.ai_agent_governance_enforcement = 3
        expect(setting).not_to be_valid
        expect(setting.errors[:duo_settings]).to be_present
        expect(setting.errors[:ai_agent_governance_enforcement]).to be_present
      end

      it 'does not validate the mode when it is unchanged' do
        setting.update_column(:duo_settings, setting.duo_settings.merge('ai_agent_governance_enforcement' => 3))
        setting.reload.valid?

        expect(setting.errors[:ai_agent_governance_enforcement]).to be_empty
      end

      it 'shows a validation error for nil' do
        setting.ai_agent_governance_enforcement = nil
        expect(setting).not_to be_valid
        expect(setting.errors[:duo_settings]).to be_present
      end

      context 'when the value is not an integer' do
        where(:value) { ['enforce', 'dry_run', true, false, '', ' '] }

        with_them do
          it 'rejects it instead of casting it to a mode' do
            setting.ai_agent_governance_enforcement = value

            expect(setting).not_to be_valid
            expect(setting.errors[:ai_agent_governance_enforcement]).to be_present
          end
        end
      end

      describe 'lock_ai_agent_governance_enforcement' do
        where(:value) { [true, false] }

        with_them do
          it 'accepts it' do
            setting.lock_ai_agent_governance_enforcement = value

            expect(setting).to be_valid
            expect(setting.errors[:duo_settings]).to be_empty
          end
        end

        it 'shows a validation error for nil' do
          setting.lock_ai_agent_governance_enforcement = nil
          expect(setting).not_to be_valid
          expect(setting.errors[:duo_settings]).to be_present
        end
      end
    end

    describe 'duo_token_usage_retention_days validations' do
      where(:days, :valid) do
        nil  | false
        89   | false
        90   | true
        1095 | true
        3650 | true
        3651 | false
      end

      with_them do
        it 'is valid only from 90 to 3650 days' do
          setting.duo_token_usage_retention_days = days

          expect(setting.valid?).to be(valid)
          expect(setting.errors[:duo_settings].empty?).to be(valid)
        end
      end
    end

    describe 'duo_settings_immutable_on_saas', feature_category: :duo_chat do
      context 'when on GitLab.com', :saas do
        it 'prevents updating duo_features_enabled' do
          setting.update_columns(duo_features_enabled: true)
          setting.duo_features_enabled = false

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating duo_remote_flows_enabled' do
          setting.update_columns(duo_remote_flows_enabled: true)
          setting.duo_remote_flows_enabled = false

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating ai_agent_governance_enforcement' do
          setting.ai_agent_governance_enforcement = 2

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating lock_ai_agent_governance_enforcement' do
          setting.lock_ai_agent_governance_enforcement = true

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating duo_code_suggestions_enabled' do
          setting.update_columns(duo_code_suggestions_enabled: true)
          setting.duo_code_suggestions_enabled = false

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating duo_scheduled_triggers_enabled' do
          setting.update_columns(duo_scheduled_triggers_enabled: true)
          setting.duo_scheduled_triggers_enabled = false

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'prevents updating lock_duo_scheduled_triggers_enabled' do
          setting.lock_duo_scheduled_triggers_enabled = true

          expect(setting).not_to be_valid
          expect(setting.errors[:base]).to include('Duo settings cannot be modified on GitLab.com')
        end

        it 'allows reading duo settings' do
          setting.update_columns(duo_features_enabled: false, duo_remote_flows_enabled: false)

          expect(setting.duo_features_enabled).to be false
          expect(setting.duo_remote_flows_enabled).to be false
        end

        it 'allows updating other settings' do
          setting.update_columns(duo_features_enabled: true)
          setting.maintenance_mode = true

          expect(setting).to be_valid
        end
      end

      context 'when not on GitLab.com' do
        it 'allows updating duo_features_enabled' do
          setting.duo_features_enabled = false

          expect(setting).to be_valid
        end

        it 'allows updating duo_remote_flows_enabled' do
          setting.duo_remote_flows_enabled = false

          expect(setting).to be_valid
        end

        it 'allows updating duo_scheduled_triggers_enabled' do
          setting.duo_scheduled_triggers_enabled = false

          expect(setting).to be_valid
        end
      end
    end
  end
end
