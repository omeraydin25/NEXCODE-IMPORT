# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Autocomplete::UsersFinder, feature_category: :code_review_workflow do
  include Ai::Catalog::FlowFactoryHelpers

  describe '#execute' do
    let(:current_user) { create(:user) }
    let(:params) { {} }

    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }

    subject(:users) do
      described_class.new(params: params, current_user: current_user, project: project, group: nil).execute.to_a
    end

    describe '#project_users' do
      let_it_be(:duo_code_review_bot) { ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot }

      context 'when project does not have access to Duo Code review' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:enabled?)
            .with(user: current_user, container: project).and_return(false)
        end

        it { is_expected.not_to include(duo_code_review_bot) }
      end

      context 'when project has access Duo Code review' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:enabled?)
            .with(user: current_user, container: project).and_return(true)
        end

        it { is_expected.to include(duo_code_review_bot) }

        context 'when the project is in a different organization than the current user' do
          let_it_be(:other_organization) { create(:organization) }
          let_it_be(:project) { create(:project, group: create(:group, organization: other_organization)) }

          it 'includes the Duo Code Review bot of the organization of the project' do
            expect(users).to include(::Users::Internal.in_organization(other_organization).duo_code_review_bot)
            expect(users).not_to include(duo_code_review_bot)
          end
        end
      end
    end

    describe 'Code Review flow service account' do
      let_it_be(:code_review_account) { create(:composite_identity_service_account_for_project, project: project) }

      before_all do
        code_review_item = create(:ai_catalog_item, :flow, :public, organization: group.organization,
          foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
        create(:ai_catalog_item_consumer, group: group, item: code_review_item, service_account: code_review_account)
      end

      it { is_expected.not_to include(code_review_account) }

      context 'when searching from the group' do
        subject(:users) do
          described_class.new(params: params, current_user: current_user, project: nil, group: group).execute.to_a
        end

        it { is_expected.not_to include(code_review_account) }
      end
    end
  end
end
