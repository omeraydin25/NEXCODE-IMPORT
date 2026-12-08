# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::PruneRemediationsWorker, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:component) { create(:sbom_component, name: 'installed', purl_type: :npm) }
  let_it_be(:component_version) { create(:sbom_component_version, component: component, version: '1.0.0') }

  let_it_be(:merged) do
    create(:dependency_management_remediation, :merged, project: project, package_name: 'merged')
  end

  let_it_be(:open_without_merge_request) do
    create(:dependency_management_remediation,
      project: project, package_name: 'orphaned', merge_request: nil, updated_at: 2.weeks.ago)
  end

  # Settled on both sides, so only the opened merge request keeps it.
  let_it_be(:open_with_live_merge_request) do
    create(:dependency_management_remediation,
      project: project,
      package_name: 'live',
      merge_request: create(:merge_request, source_project: project, updated_at: 2.weeks.ago),
      updated_at: 2.weeks.ago)
  end

  let_it_be(:dismissed_not_installed) do
    create(:dependency_management_remediation, :dismissed, project: project, package_name: 'uninstalled')
  end

  # A live dismissal stops being written once proposals for it are skipped, so
  # its age says nothing about whether it still matters.
  let_it_be(:dismissed_installed) do
    create(:sbom_occurrence, project: project, component_version: component_version, input_file_path: 'package.json')

    create(:dependency_management_remediation, :dismissed,
      project: project,
      package_name: 'installed',
      input_file_path: 'package.json',
      current_version: '1.0.0',
      dismissed_at: 2.years.ago,
      updated_at: 2.years.ago)
  end

  let(:worker) { described_class.new }
  let(:deleted_rows_key) do
    [ApplicationWorker::LOGGING_EXTRA_KEY, 'dependency_management_prune_remediations_worker', 'deleted_rows'].join('.')
  end

  subject(:perform) { worker.perform }

  shared_examples 'pruning rows that can no longer affect a decision' do
    it 'keeps only the live open row and the dismissal whose version is installed' do
      perform

      expect(DependencyManagement::Remediation.pluck(:id))
        .to contain_exactly(open_with_live_merge_request.id, dismissed_installed.id)
    end

    it 'logs the deleted rows per rule' do
      perform

      expect(worker.logging_extras[deleted_rows_key])
        .to eq(merged: 1, open_without_live_merge_request: 1, dismissed_not_installed: 1)
    end
  end

  it_behaves_like 'pruning rows that can no longer affect a decision'

  context 'when the rows span several batches' do
    before do
      stub_const("#{described_class}::BATCH_SIZE", 1)
    end

    it_behaves_like 'pruning rows that can no longer affect a decision'
  end

  it_behaves_like 'an idempotent worker'
end
