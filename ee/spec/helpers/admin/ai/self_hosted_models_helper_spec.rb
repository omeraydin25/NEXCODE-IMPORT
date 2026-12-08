# frozen_string_literal: true

require "spec_helper"

RSpec.describe Admin::Ai::SelfHostedModelsHelper, feature_category: :"self-hosted_models" do
  using RSpec::Parameterized::TableSyntax

  let(:user) { build(:user) }

  before do
    allow(helper).to receive(:current_user).and_return(user)
    allow(::Ai::TestingTermsAcceptance).to receive(:has_accepted?).and_return(true)
  end

  describe '#model_choices_as_options' do
    it 'returns an array of hashes with model options sorted alphabetically' do
      expected_result = [
        { modelValue: "CLAUDE_3", modelName: "Claude", releaseState: "GA" },
        { modelValue: "CODELLAMA", modelName: "Code Llama", releaseState: "BETA" },
        { modelValue: "CODEGEMMA", modelName: "CodeGemma", releaseState: "BETA" },
        { modelValue: "DEEPSEEKCODER", modelName: "DeepSeek Coder", releaseState: "BETA" },
        { modelValue: "EMBEDDING", modelName: "Embedding", releaseState: "BETA" },
        { modelValue: "GPT", modelName: "GPT", releaseState: "GA" },
        { modelValue: "GEMINI", modelName: "Gemini", releaseState: "BETA" },
        { modelValue: "GENERAL", modelName: "General", releaseState: "BETA" },
        { modelValue: "LLAMA3", modelName: "Llama 3", releaseState: "BETA" },
        { modelValue: "MISTRAL", modelName: "Mistral", releaseState: "GA" },
        { modelValue: "CODESTRAL", modelName: "Mistral Codestral", releaseState: "GA" },
        { modelValue: "MIXTRAL", modelName: "Mixtral", releaseState: "GA" },
        { modelValue: "QWEN", modelName: "Qwen", releaseState: "BETA" }
      ]

      expect(helper.model_choices_as_options).to eq(expected_result)
    end

    it 'humanizes the model name when there is no mapped name available' do
      allow(::Ai::SelfHostedModel).to receive(:models).and_return(["unmapped_model"])

      expect(helper.model_choices_as_options).to eq([
        {
          modelValue: "UNMAPPED_MODEL",
          modelName: "Unmapped model",
          releaseState: nil
        }
      ])
    end

    it 'filters out beta models if they are not enabled' do
      allow(::Ai::TestingTermsAcceptance).to receive(:has_accepted?).and_return(false)

      expect(helper.model_choices_as_options).to eq([
        { modelValue: "CLAUDE_3", modelName: "Claude", releaseState: "GA" },
        { modelValue: "GPT", modelName: "GPT", releaseState: "GA" },
        { modelValue: "MISTRAL", modelName: "Mistral", releaseState: "GA" },
        { modelValue: "CODESTRAL", modelName: "Mistral Codestral", releaseState: "GA" },
        { modelValue: "MIXTRAL", modelName: "Mixtral", releaseState: "GA" }
      ])
    end
  end

  describe 'permission checks' do
    where(:method_name, :permission) do
      :can_read_model_selection?              | :read_model_selection
      :can_update_model_selection?            | :update_model_selection
      :can_read_self_hosted_models?           | :read_ai_self_hosted_model
      :can_create_self_hosted_models?         | :create_ai_self_hosted_model
      :can_update_self_hosted_models?         | :update_ai_self_hosted_model
      :can_delete_self_hosted_models?         | :delete_ai_self_hosted_model
      :can_update_self_hosted_model_settings? | :update_ai_self_hosted_model_setting
    end

    with_them do
      it 'returns false if the permission is not allowed' do
        allow(Ability).to receive(:allowed?).with(user, permission).and_return(false)
        expect(helper.public_send(method_name)).to be(false)
      end

      it 'returns true if the permission is allowed' do
        allow(Ability).to receive(:allowed?).with(user, permission).and_return(true)
        expect(helper.public_send(method_name)).to be(true)
      end
    end
  end

  describe '#can_manage_dap_self_hosted_models?' do
    where(:read_allowed, :update_allowed, :expected_result) do
      false | false | false
      false | true  | false
      true  | false | false
      true  | true  | true
    end

    with_them do
      it 'returns true only when both read and update abilities are allowed' do
        allow(Ability).to receive(:allowed?).with(user, :read_dap_self_hosted_model).and_return(read_allowed)
        allow(Ability).to receive(:allowed?).with(user, :update_dap_self_hosted_model).and_return(update_allowed)
        expect(helper.can_manage_dap_self_hosted_models?).to be(expected_result)
      end
    end
  end

  describe '#instance_model_selection_view_model' do
    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_model_selection).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :update_model_selection).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :update_ai_self_hosted_model).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_dap_self_hosted_model).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :update_dap_self_hosted_model).and_return(true)
    end

    where(:read_allowed, :update_allowed, :expected_available) do
      false | false | false
      false | true  | false
      true  | false | false
      true  | true  | true
    end

    with_them do
      it 'sets modelSelectionAllowlistAvailable based on read and update abilities' do
        allow(Ability).to receive(:allowed?).with(user, :read_model_selection_allowlist).and_return(read_allowed)
        allow(Ability).to receive(:allowed?).with(user, :update_model_selection_allowlist).and_return(update_allowed)
        expect(helper.instance_model_selection_view_model)
          .to include(modelSelectionAllowlistAvailable: expected_available)
      end
    end

    describe 'permission flags' do
      let(:flags) do
        {
          canReadModelSelection: :read_model_selection,
          canUpdateModelSelection: :update_model_selection,
          canReadSelfHostedModels: :read_ai_self_hosted_model,
          canCreateSelfHostedModels: :create_ai_self_hosted_model,
          canUpdateSelfHostedModels: :update_ai_self_hosted_model,
          canDeleteSelfHostedModels: :delete_ai_self_hosted_model,
          canUpdateSelfHostedModelSettings: :update_ai_self_hosted_model_setting
        }
      end

      it 'sets each flag from its own permission' do
        flags.each_value { |permission| allow(Ability).to receive(:allowed?).with(user, permission).and_return(true) }

        flags.each do |flag, permission|
          allow(Ability).to receive(:allowed?).with(user, permission).and_return(false)

          expect(helper.instance_model_selection_view_model).to include(
            flags.keys.index_with { |key| key != flag }
          )

          allow(Ability).to receive(:allowed?).with(user, permission).and_return(true)
        end
      end
    end

    it 'exposes the instance ID for the Bedrock trust policy' do
      stub_application_setting(uuid: 'instance-uuid')

      expect(helper.instance_model_selection_view_model).to include(instanceId: 'instance-uuid')
    end

    it 'includes the self-managed purchase credits path' do
      expect(helper.instance_model_selection_view_model).to include(
        purchaseCreditsPath: ::Gitlab::Routing.url_helpers.subscription_portal_self_managed_purchase_credits_url
      )
    end

    it 'exposes the instance auto routing check' do
      allow(::Ai::ModelSelection::AutoRouting).to receive(:enabled?).with(user, namespace: nil).and_return(true)

      expect(helper.instance_model_selection_view_model).to include(autoRoutingEnabled: true)
    end

    it 'disables auto routing when the instance auto routing check fails' do
      allow(::Ai::ModelSelection::AutoRouting).to receive(:enabled?).with(user, namespace: nil).and_return(false)

      expect(helper.instance_model_selection_view_model).to include(autoRoutingEnabled: false)
    end
  end

  describe '#beta_models_enabled?' do
    it 'returns true if testing terms have been accepted' do
      expect(helper.beta_models_enabled?).to be(true)
    end

    it 'returns false if testing terms have not been accepted' do
      allow(::Ai::TestingTermsAcceptance).to receive(:has_accepted?).and_return(false)

      expect(helper.beta_models_enabled?).to be(false)
    end
  end
end
