# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::RemoveUserApprovalRulesWorker, feature_category: :code_review_workflow do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:other_project) { create(:project) }

  let(:user_ids) { [user.id] }
  let(:data) { { project_id: project.id, user_ids: user_ids } }
  let(:authorizations_event) { ProjectAuthorizations::AuthorizationsRemovedEvent.new(data: data) }

  it_behaves_like 'subscribes to event' do
    let(:event) { authorizations_event }

    it 'calls ApprovalRules::UserRulesDestroyService for the project' do
      expect_next_instance_of(ApprovalRules::UserRulesDestroyService, project_ids: [project.id]) do |service|
        expect(service).to receive(:execute).with([user.id])
      end

      consume_event(subscriber: described_class, event: authorizations_event)
    end

    context 'when the event has project_ids' do
      let(:data) { { project_ids: [project.id, other_project.id], user_ids: user_ids } }

      it 'calls ApprovalRules::UserRulesDestroyService for all the projects' do
        expect_next_instance_of(
          ApprovalRules::UserRulesDestroyService, project_ids: [project.id, other_project.id]
        ) do |service|
          expect(service).to receive(:execute).with([user.id])
        end

        consume_event(subscriber: described_class, event: authorizations_event)
      end
    end

    context 'when the project_ids are empty' do
      let(:data) { { project_ids: [], user_ids: user_ids } }

      it 'does not call ApprovalRules::UserRulesDestroyService' do
        expect(ApprovalRules::UserRulesDestroyService).not_to receive(:new)

        expect { consume_event(subscriber: described_class, event: authorizations_event) }.not_to raise_exception
      end
    end

    context 'when the user_ids are empty' do
      let(:user_ids) { [] }

      it 'does not call ApprovalRules::UserRulesDestroyService' do
        expect(ApprovalRules::UserRulesDestroyService).not_to receive(:new)

        expect { consume_event(subscriber: described_class, event: authorizations_event) }.not_to raise_exception
      end
    end
  end
end
