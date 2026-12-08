# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::UpdateReviewerStateService, feature_category: :code_review_workflow do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:merge_request) { create(:merge_request, :skip_diff_creation, reviewers: [create(:user)]) }
  let_it_be_with_reload(:non_reviewer) { create(:user) }
  let(:project) { merge_request.project }
  let(:service) { described_class.new(project: project, current_user: non_reviewer) }

  before_all do
    merge_request.project.add_developer(non_reviewer)
  end

  before do
    stub_licensed_features(multiple_merge_request_reviewers: true)
  end

  describe '#execute' do
    context 'when a non-reviewer submits a review' do
      context 'when the user submits a review' do
        where(:submitted_state) do
          %w[reviewed approved requested_changes].map { |reviewer_state| [reviewer_state] }
        end

        with_them do
          it 'creates the reviewer with the submitted state and returns success', :aggregate_failures do
            result = nil

            expect { result = service.execute(merge_request, submitted_state) }
              .to change { merge_request.merge_request_reviewers.where(user_id: non_reviewer.id).count }.by(1)

            expect(result[:status]).to eq :success
            expect(merge_request.find_reviewer(non_reviewer).state).to eq submitted_state
          end
        end
      end

      context 'and the reviewer limit is already reached' do
        before do
          stub_const('Issuable::MAX_NUMBER_OF_ASSIGNEES_OR_REVIEWERS', merge_request.reviewers.size)
        end

        it 'does not add another reviewer and returns an error', :aggregate_failures do
          result = nil

          expect { result = service.execute(merge_request, 'reviewed') }
            .not_to change { merge_request.merge_request_reviewers.count }

          expect(result[:status]).to eq :error
        end
      end

      it 'reflects the newly added reviewer in the webhook payload changes', :aggregate_failures do
        changes = nil

        allow(service).to receive(:execute_hooks) do |mr, _action, options|
          changes = mr.hook_reviewer_changes(options[:old_associations])
        end

        expect(service.execute(merge_request, 'reviewed')[:status]).to eq :success
        expect(changes).to have_key(:reviewers)

        old_reviewer_ids = changes[:reviewers].first.map { |r| r[:id] }
        new_reviewer_ids = changes[:reviewers].last.map { |r| r[:id] }

        expect(old_reviewer_ids).not_to include(non_reviewer.id)
        expect(new_reviewer_ids).to include(non_reviewer.id)
      end

      it 'records the reviewer_first_assigned_at metric' do
        service.execute(merge_request, 'reviewed')

        expect(merge_request.metrics.reload.reviewer_first_assigned_at).to be_present
      end
    end

    context 'when a Reporter is an approver through a group approval rule' do
      let_it_be_with_reload(:approver_merge_request) { create(:merge_request, :skip_diff_creation) }
      let_it_be(:reporter) { create(:user, reporter_of: approver_merge_request.project) }
      let(:project) { approver_merge_request.project }
      let(:service) { described_class.new(project: project, current_user: reporter) }

      before_all do
        approver_group = create(:group, reporters: reporter)
        protected_branch = create(:protected_branch, project: approver_merge_request.project,
          name: approver_merge_request.target_branch)

        create(:approval_project_rule, project: approver_merge_request.project, approvals_required: 1,
          groups: [approver_group], protected_branches: [protected_branch])

        approver_merge_request.reviewers << reporter
      end

      it 'sets the approved state' do
        expect(service.execute(approver_merge_request, 'approved')[:status]).to eq :success
        expect(approver_merge_request.find_reviewer(reporter)).to be_approved
      end

      it 'requests changes' do
        expect(service.execute(approver_merge_request, 'requested_changes')[:status]).to eq :success
        expect(approver_merge_request.find_reviewer(reporter)).to be_requested_changes
      end
    end

    context 'when the submitter is the Duo Code Review bot and not a project member' do
      let_it_be_with_reload(:bot_merge_request) do
        create(:merge_request, :skip_diff_creation, source_project: create(:project, :private))
      end

      let(:bot) { Users::Internal.in_organization(bot_merge_request.project.organization_id).duo_code_review_bot }
      let(:project) { bot_merge_request.project }
      let(:service) { described_class.new(project: project, current_user: bot) }

      before do
        stub_licensed_features(multiple_merge_request_reviewers: false)
        bot_merge_request.reviewers << bot
      end

      where(:state) { %w[reviewed requested_changes] }

      with_them do
        it 'sets the submitted state' do
          expect(service.execute(bot_merge_request, state)[:status]).to eq :success
          expect(bot_merge_request.find_reviewer(bot).state).to eq state
        end
      end
    end

    context 'when an approver through a group approval rule is not a project member' do
      let_it_be_with_reload(:approver_merge_request) do
        create(:merge_request, :skip_diff_creation, source_project: create(:project, :internal, :repository))
      end

      let_it_be(:approver) { create(:user) }
      let(:project) { approver_merge_request.project }
      let(:service) { described_class.new(project: project, current_user: approver) }

      before_all do
        approver_group = create(:group, developers: approver)
        protected_branch = create(:protected_branch, project: approver_merge_request.project,
          name: approver_merge_request.target_branch)

        create(:approval_project_rule, project: approver_merge_request.project, approvals_required: 1,
          groups: [approver_group], protected_branches: [protected_branch])

        approver_merge_request.reviewers << approver
      end

      it 'sets the approved state' do
        expect(service.execute(approver_merge_request, 'approved')[:status]).to eq :success
        expect(approver_merge_request.find_reviewer(approver)).to be_approved
      end
    end

    context 'when the submitter is the merge request author' do
      let(:service) { described_class.new(project: project, current_user: merge_request.author) }

      before do
        project.add_developer(merge_request.author)
      end

      it 'does not add the author as a reviewer of their own merge request', :aggregate_failures do
        expect { service.execute(merge_request, 'reviewed') }
          .not_to change { merge_request.merge_request_reviewers.count }

        expect(merge_request.find_reviewer(merge_request.author)).to be_nil
      end
    end
  end
end
