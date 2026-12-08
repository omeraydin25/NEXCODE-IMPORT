# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::UserRevocability, feature_category: :ai_governance do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:owner) { create(:user, owner_of: group) }

  let(:current_user) { owner }

  subject(:revocability) { described_class.new(user: user, group: group, current_user: current_user) }

  shared_examples 'revocable' do
    it 'is revocable' do
      expect(revocability.reason).to be_nil
    end
  end

  shared_examples 'not revocable' do |reason|
    it "is not revocable with reason #{reason}" do
      expect(revocability.reason).to eq(reason)
    end
  end

  context 'when the user is nil' do
    let(:user) { nil }

    it_behaves_like 'not revocable', :user_missing
  end

  context 'when the Owner revokes themselves' do
    let(:user) { owner }

    it_behaves_like 'revocable'
  end

  context 'when on GitLab.com', :saas do
    before do
      stub_licensed_features(credentials_inventory: true, domain_verification: true)
    end

    context 'when the user is an enterprise user of the group' do
      let(:user) { create(:enterprise_user, enterprise_group: group, developer_of: group) }

      it_behaves_like 'revocable'
    end

    context 'when the user is a member but not an enterprise user' do
      let(:user) { create(:user, developer_of: group) }

      it_behaves_like 'not revocable', :not_enterprise_user
    end

    context 'when the user is a service account the group created' do
      let(:user) { create(:user, :service_account, provisioned_by_group: group) }

      it_behaves_like 'revocable'
    end
  end

  context 'when self-managed' do
    context 'when the user is a member of the group' do
      let(:user) { create(:user, developer_of: group) }

      it_behaves_like 'revocable'
    end

    context 'when the user is only a member of a subgroup' do
      let(:user) { create(:user, developer_of: subgroup) }

      it_behaves_like 'revocable'
    end

    context 'when the user is not a member of the group' do
      let(:user) { create(:user) }

      it_behaves_like 'not revocable', :not_member
    end

    context 'when the user is a member only through a group share' do
      let_it_be(:shared_group) { create(:group) }
      let_it_be(:user) { create(:user, owner_of: shared_group) }

      before_all do
        create(:group_group_link, shared_group: group, shared_with_group: shared_group)
      end

      it_behaves_like 'not revocable', :not_member
    end

    context 'when the user is an admin who is a member of the group' do
      let(:user) { create(:admin, developer_of: group) }

      it_behaves_like 'not revocable', :instance_wide_user
    end

    context 'when the user is an auditor who is a member of the group' do
      let(:user) { create(:auditor, developer_of: group) }

      it_behaves_like 'not revocable', :instance_wide_user
    end

    context 'when the user is a project bot who is a member of the group' do
      let(:user) { create(:user, :project_bot, developer_of: group) }

      it_behaves_like 'not revocable', :instance_wide_user
    end

    context 'when the user is a service account a subgroup created' do
      let(:user) { create(:user, :service_account, provisioned_by_group: subgroup) }

      it_behaves_like 'revocable'
    end

    context 'when the user is a service account from outside the group who is a member' do
      let(:user) { create(:user, :service_account, developer_of: group) }

      it_behaves_like 'not revocable', :instance_wide_user
    end
  end
end
