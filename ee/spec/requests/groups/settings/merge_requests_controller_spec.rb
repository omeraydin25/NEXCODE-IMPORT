# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Settings::MergeRequestsController, feature_category: :code_review_workflow do
  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:admin) }

  before do
    sign_in(user)
    stub_licensed_features(group_level_merge_checks_setting: true)
    group.add_owner(user)
  end

  describe 'PATCH #update' do
    subject do
      patch group_settings_merge_requests_path(group), params: {
        group_id: group,
        namespace_setting: {
          only_allow_merge_if_pipeline_succeeds: true,
          allow_merge_on_skipped_pipeline: true,
          only_allow_merge_if_all_discussions_are_resolved: true,
          allow_merge_without_pipeline: true,
          auto_duo_code_review_enabled: true,
          duo_code_review_decisions_enabled: true
        }
      }
    end

    let(:decisions_available) { true }

    before do
      allow(::Gitlab::Duo::CodeReview).to receive_messages(
        decisions_settings_available?: decisions_available,
        automatic_review_available?: true
      )
    end

    it 'persists EE-specific merge request settings', :aggregate_failures do
      subject

      expect(group.namespace_settings.reload).to have_attributes(
        only_allow_merge_if_pipeline_succeeds: true,
        allow_merge_on_skipped_pipeline: true,
        only_allow_merge_if_all_discussions_are_resolved: true,
        allow_merge_without_pipeline: true,
        auto_duo_code_review_enabled: true,
        duo_code_review_decisions_enabled: true
      )
    end

    context 'when updating the Duo Code Review level settings' do
      subject(:update_settings) do
        patch group_settings_merge_requests_path(group), params: {
          group_id: group,
          namespace_setting: {
            duo_code_review_depth_allowed: '1',
            duo_code_review_default_depth: 'standard'
          }
        }
      end

      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:level_settings_available?).and_return(true)
      end

      it 'persists the settings' do
        update_settings

        expect(group.reload.namespace_settings).to have_attributes(
          duo_code_review_depth_allowed: true,
          duo_code_review_default_depth: 'standard'
        )
      end
    end

    context 'when Duo code review decisions are not available' do
      let(:decisions_available) { false }

      it 'does not permit the decision settings' do
        subject

        expect(group.namespace_settings.reload.attributes).to include('duo_code_review_decisions_enabled' => nil)
      end
    end
  end
end
