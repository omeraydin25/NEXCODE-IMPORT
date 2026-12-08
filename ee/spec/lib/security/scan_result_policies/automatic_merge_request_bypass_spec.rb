# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::AutomaticMergeRequestBypass, feature_category: :security_policy_management do
  describe '.enabled?' do
    let_it_be(:project) { create(:project) }

    subject(:enabled) { described_class.enabled?(project) }

    context 'when security_orchestration_policies is licensed' do
      before do
        stub_licensed_features(security_orchestration_policies: true)
      end

      it { is_expected.to be(true) }

      context 'when the merge_request_approval_policy_auto_bypass feature flag is disabled' do
        before do
          stub_feature_flags(merge_request_approval_policy_auto_bypass: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when the feature flag is enabled for a different project' do
        before do
          stub_feature_flags(merge_request_approval_policy_auto_bypass: build_stubbed(:project))
        end

        it { is_expected.to be(false) }
      end
    end

    context 'when security_orchestration_policies is not licensed' do
      before do
        stub_licensed_features(security_orchestration_policies: false)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '.eligible_author?' do
    subject(:eligible_author) { described_class.eligible_author?(user) }

    context 'with a service account' do
      let(:user) { build_stubbed(:user, :service_account) }

      it { is_expected.to be(true) }
    end

    context 'with a project bot' do
      let(:user) { build_stubbed(:user, :project_bot) }

      it { is_expected.to be(true) }
    end

    context 'with an AI service account' do
      let(:user) { build_stubbed(:user, :ai_service_account) }

      it { is_expected.to be(false) }
    end

    context 'with a human' do
      let(:user) { build_stubbed(:user) }

      it { is_expected.to be(false) }
    end

    context 'without a user' do
      let(:user) { nil }

      it { is_expected.to be(false) }
    end
  end
end
