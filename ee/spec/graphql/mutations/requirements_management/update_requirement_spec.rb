# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::RequirementsManagement::UpdateRequirement, feature_category: :requirements_management do
  include GraphqlHelpers
  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:requirement) { create(:work_item, :requirement, title: 'old title', project: project).requirement }

  let(:mutation_params) do
    {
      project_path: project.full_path,
      iid: requirement.iid.to_s,
      title: 'foo',
      description: 'some desc',
      state: 'archived',
      last_test_report_state: 'passed'
    }
  end

  subject(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  describe '#resolve' do
    shared_examples 'requirements not available' do
      it 'raises a not accessible error' do
        expect { mutation_result }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    subject(:mutation_result) do
      mutation.resolve(**mutation_params)
    end

    it_behaves_like 'requirements not available'

    context 'when user cannot update requirements' do
      before do
        stub_licensed_features(requirements: true)
        project.add_guest(current_user)
      end

      it_behaves_like 'requirements not available'
    end

    context 'when the user can update the requirement' do
      before do
        project.add_developer(current_user)
      end

      context 'when requirements feature is available' do
        before do
          stub_licensed_features(requirements: true)
        end

        it 'updates new requirement', :aggregate_failures do
          expect(mutation_result[:requirement]).to have_attributes(
            title: 'foo',
            description: 'some desc',
            state: 'archived',
            last_test_report_state: 'passed'
          )
          expect(mutation_result[:errors]).to be_empty
        end

        context 'when test report is not created' do
          let(:mutation_params) do
            {
              project_path: project.full_path,
              iid: requirement.iid.to_s,
              title: 'new title',
              last_test_report_state: 'invalid'
            }
          end

          it 'returns errors and does not update requirement', :aggregate_failures do
            expect(mutation_result[:errors]).to be_present
            expect(mutation_result[:requirement].title).to eq('old title')
          end
        end
      end

      context 'when requirements feature is disabled' do
        before do
          stub_licensed_features(requirements: false)
        end

        it_behaves_like 'requirements not available'
      end
    end
  end
end
