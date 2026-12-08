# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::MergeabilityCheckBatchWorker, feature_category: :code_review_workflow do
  subject { described_class.new }

  let_it_be(:project) { create(:project) }
  let_it_be(:another_project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project, reporter_of: another_project) }

  describe 'concurrency limit scope' do
    let(:scope) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::Scope.for(described_class) }

    before do
      stub_feature_flags("disable_sidekiq_concurrency_limit_scope_#{described_class.name}": false)
    end

    it 'caps each root namespace at 10% of the worker limit' do
      expect(scope).to have_attributes(type: :root_namespace)
      expect(scope.limit_for(100)).to eq(10)
    end

    context 'when the mergeability_check_concurrency_limit_scope flag is disabled' do
      before do
        stub_feature_flags(mergeability_check_concurrency_limit_scope: false)
      end

      it 'does not scope the worker' do
        expect(scope).to be_nil
      end
    end
  end

  describe '#perform' do
    context 'when some merge_requests do not exist' do
      it 'ignores unknown merge request ids' do
        expect(MergeRequests::MergeabilityCheckService).not_to receive(:new)

        expect(Sidekiq.logger).not_to receive(:error)

        subject.perform([1234, 5678], user.id)
      end
    end

    context 'when some merge_requests needs mergeability checks' do
      let_it_be(:mr1) do
        create(:merge_request, :unique_branches, source_project: project, merge_status: :unchecked)
      end

      let_it_be(:mr2) do
        create(:merge_request, :unique_branches, source_project: another_project, merge_status: :unchecked)
      end

      let_it_be(:mr3) do
        create(:merge_request, :unique_branches, source_project: project, merge_status: :can_be_merged)
      end

      it 'leaves marking each merge request as checking to its check, once it holds the lease' do
        expect(MergeRequest).not_to receive(:batch_mark_as_checking)

        expect_next_instance_of(MergeRequests::MergeabilityCheckService, mr1) do |service|
          expect(service).to receive(:execute).with(retry_lease: false, mark_as_checking: true)
            .and_return(ServiceResponse.success)
        end

        subject.perform([mr1.id], user.id)
      end

      context 'when another check holds the lease', :clean_gitlab_redis_shared_state do
        before do
          Gitlab::ExclusiveLease.skipping_transaction_check do
            Gitlab::ExclusiveLease.new("mergeability_check:#{mr1.id}", timeout: 1.minute).try_obtain
          end
        end

        it 'leaves the merge request unchecked' do
          subject.perform([mr1.id], user.id)

          expect(mr1.reload).to be_unchecked
        end
      end

      context 'when some of them are merged or closed' do
        let_it_be(:closed_mr) do
          create(:merge_request, :closed, :unique_branches, source_project: project, merge_status: :unchecked)
        end

        let_it_be(:merged_mr) do
          create(:merge_request, :merged, :unique_branches, source_project: project, merge_status: :unchecked)
        end

        it 'checks only the open one' do
          service = instance_double(MergeRequests::MergeabilityCheckService, execute: ServiceResponse.success)

          expect(MergeRequests::MergeabilityCheckService).to receive(:new).once.with(mr1).and_return(service)

          subject.perform([mr1.id, closed_mr.id, merged_mr.id], user.id)

          expect(closed_mr.reload).to be_unchecked
          expect(merged_mr.reload).to be_unchecked
        end
      end

      it 'executes MergeabilityCheckService on merge requests that needs to be checked' do
        expect_next_instance_of(MergeRequests::MergeabilityCheckService, mr1) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success)
        end
        expect(MergeRequests::MergeabilityCheckService).not_to receive(:new).with(mr2.id)
        expect(MergeRequests::MergeabilityCheckService).not_to receive(:new).with(mr3.id)
        expect(MergeRequests::MergeabilityCheckService).not_to receive(:new).with(1234)

        subject.perform([mr1.id, mr2.id, mr3.id, 1234], user.id)
      end

      it 'structurally logs a failed mergeability check' do
        expect_next_instance_of(MergeRequests::MergeabilityCheckService, mr1) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.error(message: "solar flares"))
        end

        expect(Sidekiq.logger).to receive(:error).once
          .with(
            merge_request_id: mr1.id,
            worker: described_class.to_s,
            message: 'Failed to check mergeability of merge request: solar flares')

        subject.perform([mr1.id], user.id)
      end

      it 'logs an expected mergeability check result at info' do
        expect_next_instance_of(MergeRequests::MergeabilityCheckService, mr1) do |service|
          expect(service).to receive(:execute)
            .and_return(ServiceResponse.error(message: 'Failed to obtain a lock', reason: :lease_taken))
        end

        expect(Sidekiq.logger).not_to receive(:error)
        expect(Sidekiq.logger).to receive(:info).once
          .with(
            merge_request_id: mr1.id,
            worker: described_class.to_s,
            message: 'Failed to check mergeability of merge request: Failed to obtain a lock')

        subject.perform([mr1.id], user.id)
      end

      context 'when user is nil' do
        let(:user) { nil }

        it 'does not run any mergeability checks' do
          expect(MergeRequests::MergeabilityCheckService).not_to receive(:new)

          subject.perform([mr1.id], user)
        end
      end

      context 'when processing merge requests across multiple projects' do
        let!(:third_project) { create(:project) }
        let!(:fourth_project) { create(:project) }
        let!(:mr1) do
          create(:merge_request, :unique_branches, source_project: project, merge_status: :can_be_merged)
        end

        let!(:mr2) do
          create(:merge_request, :unique_branches, source_project: third_project, merge_status: :can_be_merged)
        end

        let!(:mr3) do
          create(:merge_request, :unique_branches, source_project: fourth_project, merge_status: :can_be_merged)
        end

        before do
          third_project.add_developer(user)
          fourth_project.add_developer(user)
        end

        it 'avoids N+1 queries for permission checks', :request_store do
          # NOTE: merge_statuses are set to can_be_merged to focus on permission checks as
          #  avoiding N+1 with mergeability checks are tricky with update queries.
          control = ActiveRecord::QueryRecorder.new do
            described_class.new.perform([mr1.id], user.id)
          end

          expect do
            described_class.new.perform([mr1.id, mr2.id, mr3.id], user.id)
          end.not_to exceed_query_limit(control)
        end
      end
    end

    it_behaves_like 'an idempotent worker' do
      let_it_be_with_reload(:merge_request) { create(:merge_request) }
      let(:job_args) { [[merge_request.id], user.id] }

      it 'is mergeable' do
        subject

        expect(merge_request).to be_mergeable
      end
    end
  end
end
