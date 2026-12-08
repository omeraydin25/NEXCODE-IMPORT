# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Graphql::Representation::ModelSelection::FeatureSetting,
  :aggregate_failures, feature_category: :"self-hosted_models" do
  let_it_be(:group) { create(:group) }

  let(:feature) { :duo_chat } # arbitrary feature name used by unit_primitives below

  # Minimal model_definitions structure expected by the decorator
  let(:model_definitions) do
    {
      'models' => [
        { 'identifier' => 'm1', 'name' => 'Model One', 'provider' => 'anthropic',
          'description' => 'Model one description', 'cost_indicator' => '$' },
        { 'identifier' => 'm2', 'name' => 'Model Two', 'provider' => 'anthropic',
          'description' => 'Model two description', 'cost_indicator' => '$$' },
        { 'identifier' => 'm3', 'name' => 'Model Three', 'provider' => 'openai' }
      ],
      'unit_primitives' => [
        {
          'feature_setting' => feature.to_s,
          'default_model' => 'm1',
          'selectable_models' => ['m1', 'm2', '', nil, 'm2'], # duplicates and blanks should be ignored
          'dev' => {
            'selectable_models' => ['m3']
          }
        }
      ]
    }
  end

  let(:feature_setting_record) { create(:ai_feature_setting, feature: feature) }

  describe '.decorate' do
    context 'when feature_settings is nil or empty' do
      it 'returns [] for nil' do
        expect(described_class.decorate(nil, model_definitions: model_definitions)).to eq([])
      end

      it 'returns [] for empty array' do
        expect(described_class.decorate([], model_definitions: model_definitions)).to eq([])
      end
    end

    context 'when a credit gate is given' do
      it 'uses it instead of building one' do
        credit_gate = ::Ai::ModelSelection::CreditGate.new(nil)

        expect(::Ai::ModelSelection::CreditGate).not_to receive(:new)

        described_class.decorate([feature_setting_record], model_definitions: model_definitions,
          credit_gate: credit_gate)
      end

      it 'builds a separate gate for a setting from another namespace' do
        credit_gate = ::Ai::ModelSelection::CreditGate.new(group)

        expect(::Ai::ModelSelection::CreditGate).to receive(:new).with(nil).once.and_call_original

        described_class.decorate([feature_setting_record], model_definitions: model_definitions,
          credit_gate: credit_gate)
      end
    end

    context 'when feature_settings contain a matching feature (happy path)' do
      it 'decorates with default_model and selectable_models (no dev overrides)' do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(false)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(false) # non-employee => no dev overrides

        result = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: current_user
        )

        expect(result.size).to eq(1)
        dec = result.first

        expect(dec.feature_setting).to eq(feature_setting_record)
        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false }
          ]
        )
      end

      it 'does not apply dev overrides when user is not a GitLab team member' do
        allow(Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(true)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(false)

        dec = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: current_user
        ).first

        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false }
          ]
        )
      end

      it 'does not apply dev overrides when current_user is nil' do
        allow(Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(true)

        dec = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: nil
        ).first

        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false }
          ]
        )
      end

      it 'applies developer overrides when user is a GitLab team member' do
        allow(Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(true)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(true)

        result = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: current_user
        )

        dec = result.first
        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        # selectable = base + dev (unique, blanks removed)
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm3', name: 'Model Three', model_provider: 'openai', model_description: nil, cost_indicator: nil,
              effort_levels: [], requires_paid_credits: false }
          ]
        )
      end

      it 'does not apply dev overrides on self-managed instances even for employees' do
        allow(Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(false)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(true)

        dec = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: current_user
        ).first

        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false }
          ]
        )
      end

      it 'does not apply dev overrides when dev config is not present' do
        allow(Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(true)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(true)

        defs = model_definitions.deep_dup
        defs['unit_primitives'][0].delete('dev')

        dec = described_class.decorate(
          [feature_setting_record],
          model_definitions: defs,
          current_user: current_user
        ).first

        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
        expect(dec.selectable_models).to match_array(
          [
            { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
              cost_indicator: '$', effort_levels: [], requires_paid_credits: false },
            { ref: 'm2', name: 'Model Two', model_provider: 'anthropic', model_description: 'Model two description',
              cost_indicator: '$$', effort_levels: [], requires_paid_credits: false }
          ]
        )
      end
    end

    context 'when a selectable model is namespace-gated' do
      let(:feature) { :bl_security }
      let(:model_definitions) do
        {
          'models' => [
            { 'identifier' => 'm1', 'name' => 'Model One', 'provider' => 'anthropic',
              'description' => 'Model one description', 'cost_indicator' => '$' },
            { 'identifier' => 'claude_mythos_5_1', 'name' => 'Mythos', 'provider' => 'anthropic' }
          ],
          'unit_primitives' => [
            {
              'feature_setting' => feature.to_s,
              'default_model' => 'm1',
              'selectable_models' => %w[m1 claude_mythos_5_1]
            }
          ]
        }
      end

      let(:namespace_feature_setting) do
        build(:ai_namespace_feature_setting, namespace: group, feature: feature)
      end

      context 'when the namespace is not eligible' do
        before do
          stub_feature_flags(mythos_restricted_namespace_model: false)
        end

        it 'excludes the gated model from selectable_models' do
          dec = described_class.decorate(
            [namespace_feature_setting],
            model_definitions: model_definitions
          ).first

          expect(dec.selectable_models.map { |m| m[:ref] }).to contain_exactly('m1')
        end
      end

      context 'when the namespace is eligible' do
        before do
          stub_feature_flags(mythos_restricted_namespace_model: group)
        end

        it 'includes the gated model in selectable_models' do
          dec = described_class.decorate(
            [namespace_feature_setting],
            model_definitions: model_definitions
          ).first

          expect(dec.selectable_models.map { |m| m[:ref] }).to contain_exactly('m1', 'claude_mythos_5_1')
        end
      end

      context 'when the record has no namespace (instance-level setting)' do
        let(:instance_level_record) do
          double(feature: feature, model_allowlist_supported?: false) # rubocop:disable RSpec/VerifiedDoubles -- no namespace by design
        end

        it 'includes the gated model, since this gate does not apply outside namespaces' do
          dec = described_class.decorate(
            [instance_level_record],
            model_definitions: model_definitions
          ).first

          expect(dec.selectable_models.map { |m| m[:ref] }).to contain_exactly('m1', 'claude_mythos_5_1')
        end
      end
    end

    context 'when no unit_primitives entry matches the feature' do
      it 'filters out the feature_setting (returns [])' do
        defs = {
          'models' => model_definitions['models'],
          'unit_primitives' => [
            { 'feature_setting' => 'some_other_feature', 'default_model' => 'm1', 'selectable_models' => ['m1'] }
          ]
        }

        result = described_class.decorate(
          [feature_setting_record],
          model_definitions: defs
        )

        expect(result).to eq([])
      end
    end

    context 'when a referenced model identifier is missing' do
      it 'raises ArgumentError (default_model missing)' do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(false)
        bad_defs = model_definitions.deep_dup
        bad_defs['unit_primitives'][0]['default_model'] = 'ghost'

        expect do
          described_class.decorate([feature_setting_record], model_definitions: bad_defs)
        end.to raise_error(ArgumentError, /Model reference was not found/)
      end

      it 'raises ArgumentError (selectable_models contains unknown id)' do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(false)
        bad_defs = model_definitions.deep_dup
        bad_defs['unit_primitives'][0]['selectable_models'] = %w[m1 ghost]

        expect do
          described_class.decorate([feature_setting_record], model_definitions: bad_defs)
        end.to raise_error(ArgumentError, /Model reference was not found/)
      end
    end

    context 'when model_definitions are not passed in but exist on the record' do
      it 'uses feature_setting.model_definitions from DB' do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(false)
        fs = build(:ai_feature_setting, feature: feature)
        allow(fs).to receive(:model_definitions).and_return(model_definitions)

        dec = described_class.decorate([fs]).first
        expect(dec.default_model).to eq(
          { ref: 'm1', name: 'Model One', model_provider: 'anthropic', model_description: 'Model one description',
            cost_indicator: '$', effort_levels: [], requires_paid_credits: false }
        )
      end
    end

    context 'when model_definitions arg is nil and feature_setting does not respond to model_definitions' do
      it 'returns an empty array without raising an error' do
        fs = build(:ai_feature_setting, feature: feature)

        result = described_class.decorate([fs], model_definitions: nil)

        expect(result).to eq([])
      end
    end

    context 'when the feature setting record supports the model allowlist' do
      let(:feature) { :duo_agent_platform_agentic_chat }

      let_it_be(:group) { create(:group) }
      let(:namespace_feature_setting) do
        build(
          :ai_namespace_feature_setting,
          namespace: group,
          feature: feature,
          offered_model_ref: 'm1',
          model_allowlist_enabled: true,
          model_allowlist_gitlab_model_refs: %w[m2]
        )
      end

      before do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(true)
      end

      it 'decorates the allow_list payload using the offered models' do
        dec = described_class.decorate(
          [namespace_feature_setting],
          model_definitions: model_definitions,
          current_user: nil
        ).first

        expect(dec.allow_list[:enabled]).to be(true)
        rows_by_ref = dec.allow_list[:models].index_by { |m| m[:ref] }
        expect(rows_by_ref['m1'])
          .to have_attributes(allowed: true, currently_chosen_model_for_feature: true)
        expect(rows_by_ref['m2'])
          .to have_attributes(allowed: true, currently_chosen_model_for_feature: false)
      end
    end

    context 'when the credit gate applies' do
      let(:feature) { :duo_agent_platform_agentic_chat }
      let(:model_definitions) do
        super().deep_dup.tap do |defs|
          defs['models'].find { |m| m['identifier'] == 'm2' }['requires_paid_credits'] = true
        end
      end

      let(:namespace_feature_setting) do
        build(
          :ai_namespace_feature_setting,
          namespace: group,
          feature: feature,
          offered_model_ref: 'm1',
          model_allowlist_enabled: true,
          model_allowlist_gitlab_model_refs: %w[m2]
        )
      end

      let(:decorated) do
        described_class.decorate(
          [namespace_feature_setting],
          model_definitions: model_definitions,
          current_user: nil
        ).first
      end

      before do
        stub_saas_features(gitlab_com_subscriptions: true)
        allow(group).to receive_messages(
          trial_active?: true,
          actual_plan_name: ::Plan::ULTIMATE_TRIAL,
          has_active_gitlab_credits_add_on?: false
        )
      end

      it 'flags only the gated models in selectable_models' do
        models_by_ref = decorated.selectable_models.index_by { |m| m[:ref] }

        expect(models_by_ref['m1'][:requires_paid_credits]).to be(false)
        expect(models_by_ref['m2'][:requires_paid_credits]).to be(true)
      end

      it 'carries the flag through to the allow_list rows' do
        rows_by_ref = decorated.allow_list[:models].index_by { |m| m[:ref] }

        expect(rows_by_ref['m1'][:requires_paid_credits]).to be(false)
        expect(rows_by_ref['m2'][:requires_paid_credits]).to be(true)
      end

      context 'when the default model is not gated' do
        it 'leaves the default model unflagged' do
          expect(decorated.default_model[:requires_paid_credits]).to be(false)
        end
      end

      context 'when the default model is the gated one' do
        let(:model_definitions) do
          super().deep_dup.tap { |defs| defs['unit_primitives'][0]['default_model'] = 'm2' }
        end

        it 'flags the default model' do
          expect(decorated.default_model[:requires_paid_credits]).to be(true)
        end
      end

      context 'when the namespace is not gated' do
        before do
          allow(group).to receive(:has_active_gitlab_credits_add_on?).and_return(true)
        end

        it 'leaves every model unflagged' do
          expect(decorated.selectable_models.map { |m| m[:requires_paid_credits] }).to all(be(false))
          expect(decorated.allow_list[:models].map { |m| m[:requires_paid_credits] }).to all(be(false))
        end
      end
    end

    context 'when decorating several feature settings for one namespace' do
      let(:features) { %i[duo_chat duo_agent_platform_agentic_chat review_merge_request] }

      let(:model_definitions) do
        {
          'models' => [{ 'identifier' => 'm1', 'name' => 'Model One', 'provider' => 'anthropic' }],
          'unit_primitives' => features.map do |feature_name|
            { 'feature_setting' => feature_name.to_s, 'default_model' => 'm1', 'selectable_models' => %w[m1] }
          end
        }
      end

      let(:namespace_feature_settings) do
        features.map do |feature_name|
          build(:ai_namespace_feature_setting, namespace: group, feature: feature_name, offered_model_ref: 'm1')
        end
      end

      before do
        stub_saas_features(gitlab_com_subscriptions: true)
        allow(group).to receive_messages(trial_active?: true, actual_plan_name: ::Plan::ULTIMATE_TRIAL)
      end

      it 'checks the credits add-on once rather than once per feature setting' do
        recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          described_class.decorate(namespace_feature_settings, model_definitions: model_definitions)
        end

        expect(recorder.log.grep(/subscription_add_on_purchases/).size).to eq(1)
      end
    end

    context 'when the feature setting record is allowlist-capable but not Agentic Chat' do
      let(:feature) { :duo_chat }

      let_it_be(:group) { create(:group) }
      let(:namespace_feature_setting) do
        build(
          :ai_namespace_feature_setting,
          namespace: group,
          feature: feature,
          offered_model_ref: 'm1',
          model_allowlist_enabled: true,
          model_allowlist_gitlab_model_refs: %w[m2]
        )
      end

      before do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(true)
      end

      it 'leaves allow_list nil because allowlists are Agentic-Chat-only in v1' do
        dec = described_class.decorate(
          [namespace_feature_setting],
          model_definitions: model_definitions,
          current_user: nil
        ).first

        expect(dec.allow_list).to be_nil
      end
    end

    context 'when the feature setting record does not support the model allowlist' do
      it 'leaves allow_list nil' do
        allow(Gitlab::Saas).to receive(:feature_available?).and_return(false)
        current_user = build(:user)
        allow(current_user).to receive(:gitlab_team_member?).and_return(false)

        dec = described_class.decorate(
          [feature_setting_record],
          model_definitions: model_definitions,
          current_user: current_user
        ).first

        expect(dec.allow_list).to be_nil
      end
    end
  end
end
