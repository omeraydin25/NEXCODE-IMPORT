# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::SyncReportsToReportApprovalRulesWorker, feature_category: :repository_services do
  it 'is labeled as low urgency' do
    expect(described_class.get_urgency).to eq(:low)
  end

  describe 'idempotency' do
    let_it_be(:pipeline) { create(:ci_pipeline, :success) }
    let(:job_args) { [pipeline.id] }

    it_behaves_like 'an idempotent worker'
  end

  describe '#perform' do
    include ProjectForksHelper

    let_it_be(:project) { create(:project, :repository) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }

    let(:sync_service) { instance_double(Ci::SyncReportsToApprovalRulesService, execute: true) }

    subject(:perform) { described_class.new.perform(pipeline.id) }

    shared_examples 'syncs the approval rules' do
      it 'executes SyncReportsToApprovalRulesService and enqueues UpdateApprovalRulesForRelatedMrsWorker' do
        expect(Ci::SyncReportsToApprovalRulesService).to receive(:new).with(pipeline).once.and_return(sync_service)
        expect(Ci::UpdateApprovalRulesForRelatedMrsWorker).to receive(:perform_async).with(pipeline.id)

        perform
      end
    end

    shared_examples 'skips the sync' do
      it 'does not execute SyncReportsToApprovalRulesService nor enqueue UpdateApprovalRulesForRelatedMrsWorker' do
        expect(Ci::SyncReportsToApprovalRulesService).not_to receive(:new)
        expect(Ci::UpdateApprovalRulesForRelatedMrsWorker).not_to receive(:perform_async)

        perform
      end
    end

    context 'when the project has no merge request approval rules' do
      it_behaves_like 'skips the sync'
    end

    context 'when the project has a code coverage rule' do
      before do
        create(:report_approver_rule, :code_coverage, merge_request: merge_request)
      end

      it_behaves_like 'syncs the approval rules'
    end

    context 'when the project has a license scanning policy rule' do
      before do
        create(:report_approver_rule, :license_scanning, merge_request: merge_request)
      end

      it_behaves_like 'syncs the approval rules'
    end

    context 'when the pipeline belongs to a fork whose merge request targets a project with policy rules' do
      let_it_be(:fork) { fork_project(project, nil, repository: true) }
      let_it_be(:fork_merge_request) do
        create(:merge_request, source_project: fork, target_project: project, source_branch: 'feature')
      end

      let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: fork, ref: 'feature') }

      before do
        create(:report_approver_rule, :license_scanning, merge_request: fork_merge_request)
      end

      it_behaves_like 'syncs the approval rules'
    end

    context 'when pipeline is missing' do
      it 'does not execute SyncReportsToApprovalRulesService' do
        expect(Ci::SyncReportsToApprovalRulesService).not_to receive(:new)

        described_class.new.perform(non_existing_record_id)
      end
    end
  end
end
