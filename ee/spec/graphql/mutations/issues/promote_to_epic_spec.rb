# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Issues::PromoteToEpic, feature_category: :team_planning do
  include GraphqlHelpers
  let(:new_epic_group) { nil }

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:current_user) { create(:user) }

  before do
    stub_licensed_features(epics: true)
  end

  subject(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  RSpec.shared_examples 'successfully promotes issue to epic' do
    it 'returns the issue and the epic', :aggregate_failures do
      expect(mutated_issue).to eq(issue)
      expect(mutated_issue.state).to eq('closed')
      expect(issue.reload.promoted_to_epic_id).to eq(epic.id)
      expect(epic).not_to be_nil
      expect(epic.title).to eq(issue.title)
      expect(epic.group).to eq(epic_group)
      expect(mutation_result[:errors]).to be_empty
    end
  end

  describe '#resolve' do
    let(:mutated_issue) { mutation_result[:issue] }
    let(:epic) { mutation_result[:epic] }

    subject(:mutation_result) do
      mutation.resolve(
        project_path: issue.project.full_path,
        iid: issue.iid,
        group_path: new_epic_group&.full_path
      )
    end

    it 'raises an error if the resource is not accessible to the user' do
      expect { mutation_result }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
    end

    context 'when issue is accessible to the user' do
      before do
        project.add_developer(current_user)
      end

      context 'when the user cannot promote the issue' do
        it 'returns the issue and the errors', :aggregate_failures do
          expect(mutated_issue).to eq(issue)
          expect(epic).to be_nil
          expect(mutation_result[:errors]).to eq(['Cannot promote issue due to insufficient permissions.'])
        end
      end

      context 'when the user can promote the issue' do
        before do
          group.add_reporter(current_user)
        end

        it_behaves_like 'successfully promotes issue to epic' do
          let(:epic_group) { group }
        end

        context 'when destination group does not exist' do
          let(:new_epic_group) { double('group', full_path: 'non-existing') }
          let(:user) { create(:user, :admin) }

          it 'raises an error if the resource is not accessible to the user' do
            expect { mutation_result }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
          end
        end
      end
    end
  end
end
