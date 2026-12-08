# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sbom::SyncProjectTraversalIdsWorker, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:sbom_occurrence) { create(:sbom_occurrence, traversal_ids: [], project: project) }

  let(:job_args) { project.id }

  subject(:perform) { described_class.new.perform(job_args) }

  it_behaves_like 'an idempotent worker'

  it 'has a concurrency limit' do
    expect(described_class.get_concurrency_limit).to eq(25)
  end

  it 'defers on the gitlab_sec database health signal for sbom_occurrences' do
    expect(described_class.database_health_check_attrs).to include(
      gitlab_schema: :gitlab_sec, tables: [:sbom_occurrences], delay_by: 1.minute
    )
  end

  it 'changes the `traversal_ids` of the record' do
    expect { perform }.to change { sbom_occurrence.reload.traversal_ids }.from([]).to(project.namespace.traversal_ids)
  end
end
