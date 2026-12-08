# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Users::IdentityVerification::AuthorizeExternalParticipants, :saas_gitlab_com_subscriptions,
  feature_category: :service_desk do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:free_group) { create(:group_with_plan, plan: :free_plan) }
  let_it_be(:trial_group) { create(:group_with_plan, plan: :ultimate_trial_plan) }
  let_it_be(:opensource_group) { create(:group_with_plan, plan: :opensource_plan) }
  let_it_be(:paid_group) { create(:group_with_plan, plan: :ultimate_plan) }
  let_it_be(:new_user) { create(:user, created_at: described_class::GRANDFATHERED_BEFORE + 1.day) }
  let_it_be(:old_user) { create(:user, created_at: described_class::GRANDFATHERED_BEFORE - 1.day) }

  describe '#identity_verification_required?' do
    subject { described_class.new(user: user, root_namespace: group).identity_verification_required? }

    where(:group, :user, :verified, :saas, :expected) do
      ref(:free_group)       | ref(:new_user) | false | true  | true
      ref(:trial_group)      | ref(:new_user) | false | true  | true
      ref(:free_group)       | ref(:new_user) | true  | true  | false
      ref(:opensource_group) | ref(:new_user) | false | true  | true
      ref(:paid_group)       | ref(:new_user) | false | true  | false
      ref(:free_group)       | ref(:old_user) | false | true  | false
      ref(:free_group)       | ref(:new_user) | false | false | false
    end

    with_them do
      before do
        stub_saas_features(identity_verification: saas)
        allow(user).to receive(:identity_verified?).and_return(verified)
      end

      it { is_expected.to be(expected) }
    end

    context 'without a user' do
      subject { described_class.new(user: nil, root_namespace: free_group).identity_verification_required? }

      before do
        stub_saas_features(identity_verification: true)
      end

      it { is_expected.to be(false) }
    end

    context 'when the feature flag is disabled' do
      let(:user) { new_user }
      let(:group) { free_group }

      before do
        stub_saas_features(identity_verification: true)
        allow(user).to receive(:identity_verified?).and_return(false)
        stub_feature_flags(service_desk_external_participants_identity_verification: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when the feature flag is enabled for another root namespace only' do
      let(:user) { new_user }
      let(:group) { free_group }

      before do
        stub_saas_features(identity_verification: true)
        allow(user).to receive(:identity_verified?).and_return(false)
        stub_feature_flags(service_desk_external_participants_identity_verification: paid_group)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#error_response' do
    subject(:response) { described_class.new(user: new_user, root_namespace: free_group).error_response }

    it 'logs the refusal and returns an error', :aggregate_failures do
      expect(Gitlab::AppLogger).to receive(:info).with(
        Labkit::Fields::LOG_MESSAGE => 'Identity verification required to add external email participants',
        Labkit::Fields::CLASS_NAME => described_class.name,
        Labkit::Fields::GL_USER_ID => new_user.id,
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => free_group.id,
        plan: 'free'
      )

      expect(response).to be_error
      expect(response.reason).to eq(:identity_verification_required)
    end
  end

  describe '.for_project' do
    it 'uses the root namespace of the project' do
      project = create(:project, group: create(:group, parent: free_group))

      expect(described_class.for_project(user: new_user, project: project).root_namespace).to eq(free_group)
    end
  end
end
