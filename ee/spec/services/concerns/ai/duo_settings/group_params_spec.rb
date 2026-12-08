# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoSettings::GroupParams, feature_category: :groups_and_projects do
  describe 'DUO_SETTINGS_PARAM_KEYS' do
    let(:separately_gated_settings) do
      {
        ai_custom_instructions: 'a CE setting that needs no license',
        auto_duo_code_review_enabled: 'dropped unless automatic_review_available?',
        auto_duo_code_review_on_push_enabled: 'dropped unless automatic_review_available?',
        lock_auto_duo_code_review_on_push_enabled: 'not accepted by any group write path',
        duo_code_review_decisions_enabled: 'dropped unless decisions_settings_available?',
        duo_code_review_depth_allowed: 'dropped unless level_settings_available?',
        duo_code_review_default_depth: 'dropped unless level_settings_available?'
      }
    end

    it 'covers every Duo namespace setting' do
      duo_settings = NamespaceSetting.allowed_namespace_settings_params.grep(/duo|(\A|_)ai_|prompt_cache/)
      uncovered = duo_settings - separately_gated_settings.keys - described_class::DUO_SETTINGS_PARAM_KEYS

      expect(uncovered).to be_empty,
        "Add #{uncovered.join(', ')} to SERVICE_ONLY_AI_FEATURES_PARAMS so groups without Duo access " \
          "can't save them, or to separately_gated_settings with the check that gates them."
    end
  end
end
