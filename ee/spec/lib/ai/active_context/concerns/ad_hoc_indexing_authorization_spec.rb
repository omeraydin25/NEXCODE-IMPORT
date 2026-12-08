# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ActiveContext::Concerns::AdHocIndexingAuthorization, feature_category: :semantic_code_search do
  let_it_be(:root_group) { create(:group) }

  let_it_be(:project) { create(:project, group: root_group) }
  let_it_be_with_refind(:user) { create(:user) }

  let(:test_class) do
    Class.new do
      include Ai::ActiveContext::Concerns::AdHocIndexingAuthorization

      public :user_authorized_for_ad_hoc_indexing?
    end
  end

  describe '#user_authorized_for_ad_hoc_indexing?' do
    subject(:authorized) { test_class.new.user_authorized_for_ad_hoc_indexing?(user, project) }

    context 'when not on SaaS' do
      it { is_expected.to be(true) }
    end

    context 'when on SaaS' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
      end

      describe 'checking the user membership' do
        context 'when the project is in a group namespace' do
          context 'when the user is not a member' do
            it { is_expected.to be(false) }
          end

          context 'when the user is a member of the root group' do
            before_all do
              root_group.add_guest(user)
            end

            it { is_expected.to be(true) }

            context 'when the user is banned from the group' do
              before_all do
                create(:namespace_ban, namespace: root_group, user: user)
              end

              it { is_expected.to be(false) }
            end
          end

          context 'when the user is a member of a subgroup with no projects' do
            let_it_be(:sub_group) { create(:group, parent: root_group) }

            before_all do
              sub_group.add_guest(user)
            end

            it { is_expected.to be(true) }
          end

          context 'when the user is a member of a project under the root group' do
            before_all do
              project.add_guest(user)
            end

            it { is_expected.to be(true) }
          end
        end

        context 'when the project is in a personal namespace' do
          let_it_be(:personal_namespace_owner) { create(:user, :with_namespace) }
          let_it_be(:project) { create(:project, namespace: personal_namespace_owner.namespace) }

          context 'when the user is not a member' do
            it { is_expected.to be(false) }
          end

          context 'when the user owns the namespace' do
            let(:user) { personal_namespace_owner }

            it { is_expected.to be(true) }
          end

          context 'when the user is a member of the project' do
            before_all do
              project.add_guest(user)
            end

            it { is_expected.to be(true) }
          end
        end
      end
    end
  end
end
