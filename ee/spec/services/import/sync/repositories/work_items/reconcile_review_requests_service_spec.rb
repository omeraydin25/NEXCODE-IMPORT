# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::ReconcileReviewRequestsService,
  :clean_gitlab_redis_shared_state, feature_category: :importers do
  include Import::UserMappingHelper
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project, :in_group, :github_import, :import_user_mapping_enabled) }
  let_it_be(:repository) { create(:import_sync_repository, :oauth, project: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:alice_source_user) { generate_source_user(project, 1) }
  let_it_be(:bob_source_user) { generate_source_user(project, 2) }
  let_it_be(:carol_source_user) { generate_source_user(project, 3) }

  let(:alice) { alice_source_user.placeholder_user }
  let(:bob) { bob_source_user.placeholder_user }
  let(:carol) { carol_source_user.placeholder_user }
  let(:alice_github) { { id: 1, login: 'alice' } }
  let(:bob_github) { { id: 2, login: 'bob' } }
  let(:carol_github) { { id: 3, login: 'carol' } }
  let(:requested_reviewers) { [alice_github, bob_github] }
  let(:reviews) { [] }
  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:fence) { instance_spy(Import::Sync::Repositories::ApplicationLease::Context, verify!: true) }
  let(:user_references) { placeholder_user_references(Import::SOURCE_GITHUB, project.import_state.id) }

  subject(:service) do
    described_class.new(repository, client: client, verify_fence: -> { fence.verify! })
  end

  def execute
    service.execute(merge_request, requested_reviewers: requested_reviewers, reviews: reviews)
  end

  def reviewer_states
    merge_request.merge_request_reviewers.reload.to_h { |reviewer| [reviewer.user_id, reviewer.state] }
  end

  def review(user, state)
    { user: user, state: state }
  end

  describe '#execute' do
    context 'when users are requested as reviewers' do
      it 'adds an unreviewed reviewer for each of them' do
        expect { execute }.to change { merge_request.merge_request_reviewers.count }.by(2)

        expect(reviewer_states).to eq(alice.id => 'unreviewed', bob.id => 'unreviewed')
      end

      it 'pushes a placeholder user reference for each added reviewer' do
        allow(Import::DirectReassignService).to receive(:supported?).and_return(false)

        execute

        reviewers = merge_request.merge_request_reviewers.reload.index_by(&:user_id)
        expect(user_references).to match_array([
          ['MergeRequestReviewer', reviewers[alice.id].id, 'user_id', alice_source_user.id],
          ['MergeRequestReviewer', reviewers[bob.id].id, 'user_id', bob_source_user.id]
        ])
      end

      it 'changes nothing when applied twice' do
        execute

        expect { execute }.not_to change { merge_request.merge_request_reviewers.reload.map(&:attributes) }
      end

      it 'does not insert a reviewer that already exists' do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: alice, state: 'unreviewed')
        allow(MergeRequestReviewer).to receive(:create!).and_call_original

        execute

        expect(MergeRequestReviewer).to have_received(:create!).once
        expect(reviewer_states).to eq(alice.id => 'unreviewed', bob.id => 'unreviewed')
      end

      it 'does not import anything when every requested reviewer already exists' do
        [alice, bob].each do |user|
          create(:merge_request_reviewer, merge_request: merge_request, reviewer: user, state: 'unreviewed')
        end

        expect(Gitlab::GithubImport::Importer::PullRequests::ReviewRequestImporter).not_to receive(:new)

        execute
      end

      it 'verifies the fence once' do
        execute

        expect(fence).to have_received(:verify!).once
      end

      it 'skips the GitHub ghost user' do
        github_ghost = { id: 99, login: 'ghost' }

        service.execute(merge_request, requested_reviewers: [alice_github, github_ghost], reviews: reviews)

        expect(reviewer_states).to eq(alice.id => 'unreviewed')
      end
    end

    context 'when the fence fails' do
      let(:reviews) { [review(alice_github, 'APPROVED')] }

      before do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: alice, state: 'reviewed')
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: carol, state: 'unreviewed')
        allow(fence).to receive(:verify!)
          .and_raise(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')
      end

      it 'raises and changes no reviewer' do
        expect { execute }.to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

        expect(reviewer_states).to eq(alice.id => 'reviewed', carol.id => 'unreviewed')
      end
    end

    context 'when a requested user already has a reviewer in a later state' do
      where(:state) { %w[reviewed approved requested_changes] }

      with_them do
        before do
          create(:merge_request_reviewer, merge_request: merge_request, reviewer: alice, state: state)
        end

        it 'keeps that state' do
          execute

          expect(reviewer_states).to include(alice.id => state)
        end
      end
    end

    context 'when a reviewer is no longer requested' do
      before do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: carol, state: 'unreviewed')
      end

      it 'removes the reviewer that has not reviewed' do
        execute

        expect(reviewer_states.keys).to match_array([alice.id, bob.id])
      end

      it 'deletes the loaded reviewers by id' do
        expect { execute }.to make_queries_matching(
          /DELETE FROM "merge_request_reviewers" WHERE .*"merge_request_reviewers"."id" (=|IN) /, 1
        )
      end

      it 'runs no delete when every unreviewed reviewer is still requested' do
        MergeRequestReviewer.find_by!(merge_request: merge_request, reviewer: carol).destroy!

        expect { execute }.not_to make_queries_matching(/DELETE FROM "merge_request_reviewers"/)
      end

      it 'removes every reviewer that has not reviewed when nobody is requested' do
        service.execute(merge_request, requested_reviewers: [], reviews: reviews)

        expect(reviewer_states).to be_empty
      end

      where(:state) { %w[reviewed approved requested_changes review_started unapproved] }

      with_them do
        it 'keeps the reviewer' do
          MergeRequestReviewer.find_by!(merge_request: merge_request, reviewer: carol).update!(state: state)

          execute

          expect(reviewer_states).to include(carol.id => state)
        end
      end

      it 'leaves the reviewers of other merge requests alone' do
        other_reviewer = create(:merge_request_reviewer, reviewer: carol, state: 'unreviewed')

        execute

        expect(other_reviewer.reload).to be_persisted
      end
    end

    context 'when GitHub did not send requested reviewers' do
      let(:requested_reviewers) { nil }

      before do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: carol, state: 'unreviewed')
      end

      it 'changes nothing' do
        expect { execute }.not_to change { reviewer_states }
        expect(fence).not_to have_received(:verify!)
      end
    end

    context 'when a reviewer submitted a review that GitHub no longer lists as requested' do
      let(:requested_reviewers) { [bob_github] }

      before do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: alice, state: 'unreviewed')
      end

      where(:github_state, :gitlab_state) do
        'APPROVED'          | 'approved'
        'CHANGES_REQUESTED' | 'requested_changes'
        'COMMENTED'         | 'reviewed'
        'DISMISSED'         | 'unapproved'
      end

      with_them do
        let(:reviews) { [review(alice_github, github_state)] }

        it 'moves the reviewer to the matching state instead of removing them' do
          execute

          expect(reviewer_states).to include(alice.id => gitlab_state)
        end
      end

      context 'with several reviews from the same user' do
        let(:reviews) do
          [review(alice_github, 'COMMENTED'), review(alice_github, 'APPROVED'),
            review(alice_github, 'CHANGES_REQUESTED')]
        end

        it 'uses the latest one' do
          execute

          expect(reviewer_states).to include(alice.id => 'requested_changes')
        end
      end

      context 'with a pending review' do
        let(:reviews) { [review(alice_github, 'APPROVED'), review(alice_github, 'PENDING')] }

        it 'ignores the pending review' do
          execute

          expect(reviewer_states).to include(alice.id => 'approved')
        end
      end

      context 'with a pending review by a user that was never mapped' do
        let(:reviews) { [review({ id: 77, login: 'dave' }, 'PENDING')] }

        it 'does not map the author of the pending review' do
          expect { execute }.not_to change { Import::SourceUser.count }
        end
      end

      context 'with a later review in another state' do
        where(:github_states, :gitlab_state) do
          %w[APPROVED COMMENTED]          | 'approved'
          %w[CHANGES_REQUESTED COMMENTED] | 'requested_changes'
          %w[APPROVED DISMISSED]          | 'unapproved'
          %w[COMMENTED APPROVED]          | 'approved'
        end

        with_them do
          let(:reviews) { github_states.map { |github_state| review(alice_github, github_state) } }

          it 'keeps the approval or requested changes through a later comment only' do
            execute

            expect(reviewer_states).to include(alice.id => gitlab_state)
          end
        end
      end

      context 'with a review by the GitHub ghost user' do
        let(:reviews) { [review({ id: 99, login: 'ghost' }, 'APPROVED')] }

        it 'ignores the review' do
          execute

          expect(reviewer_states.keys).to contain_exactly(bob.id)
        end
      end

      context 'when several GitHub users map to the same GitLab user' do
        let(:requested_reviewers) { [alice_github] }
        let(:reviews) { [review(bob_github, 'APPROVED')] }

        before do
          allow_next_instance_of(Gitlab::GithubImport::UserFinder) do |finder|
            allow(finder).to receive(:user_id_for).and_return(alice.id)
          end
        end

        it 'keeps the reviewer unreviewed while one of them is still requested' do
          execute

          expect(reviewer_states).to eq(alice.id => 'unreviewed')
        end
      end

      context 'with a review that has no author' do
        let(:reviews) { [review(nil, 'APPROVED')] }

        it 'ignores the review and removes the reviewer that has not reviewed' do
          execute

          expect(reviewer_states.keys).to contain_exactly(bob.id)
        end
      end

      context 'when the reviewer already moved past the unreviewed state' do
        where(:current_state, :github_state, :gitlab_state) do
          'reviewed'          | 'APPROVED'          | 'approved'
          'reviewed'          | 'CHANGES_REQUESTED' | 'requested_changes'
          'approved'          | 'CHANGES_REQUESTED' | 'requested_changes'
          'approved'          | 'DISMISSED'         | 'unapproved'
          'requested_changes' | 'APPROVED'          | 'approved'
          'unapproved'        | 'APPROVED'          | 'approved'
          'approved'          | 'APPROVED'          | 'approved'
        end

        with_them do
          let(:reviews) { [review(alice_github, github_state)] }

          before do
            MergeRequestReviewer.find_by!(merge_request: merge_request, reviewer: alice).update!(state: current_state)
          end

          it 'follows the latest review on GitHub' do
            execute

            expect(reviewer_states).to include(alice.id => gitlab_state)
          end
        end
      end

      describe 'updated_at of the reviewer' do
        let(:alice_reviewer) { MergeRequestReviewer.find_by!(merge_request: merge_request, reviewer: alice) }
        let(:reviews) { [review(alice_github, github_state)] }

        before do
          alice_reviewer.update!(state: 'approved', updated_at: 1.day.ago)
        end

        context 'when the review state did not change' do
          let(:github_state) { 'APPROVED' }

          it 'is not updated' do
            expect { execute }.not_to change { alice_reviewer.reload.updated_at }
          end
        end

        context 'when the review state changed' do
          let(:github_state) { 'CHANGES_REQUESTED' }

          it 'is set to the time of the change', :freeze_time do
            execute

            expect(alice_reviewer.reload.updated_at).to be_like_time(Time.current)
          end
        end
      end

      context 'when the author of the review has no reviewer on the merge request' do
        let(:reviews) { [review(carol_github, 'APPROVED')] }

        it 'does not add them as a reviewer' do
          execute

          expect(reviewer_states.keys).not_to include(carol.id)
        end
      end

      context 'when the author of the review is requested again' do
        let(:requested_reviewers) { [alice_github, bob_github] }
        let(:reviews) { [review(alice_github, 'APPROVED')] }

        it 'keeps the reviewer unreviewed' do
          execute

          expect(reviewer_states).to include(alice.id => 'unreviewed')
        end
      end
    end

    describe 'cached merge request counts' do
      let(:requested_reviewers) { [alice_github] }
      let(:reviews) { [review(bob_github, 'APPROVED')] }

      before do
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: carol, state: 'unreviewed')
        create(:merge_request_reviewer, merge_request: merge_request, reviewer: bob, state: 'unreviewed')
        allow(Rails.cache).to receive(:delete).and_call_original
      end

      it 'is invalidated for added, removed and updated reviewers' do
        execute

        [alice, bob, carol].each do |user|
          expect(Rails.cache).to have_received(:delete)
            .with(['users', user.id, 'review_requested_open_merge_requests_count'])
        end
      end
    end
  end
end
