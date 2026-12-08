# frozen_string_literal: true

RSpec.shared_context 'with the latest ML run metrics read from their table' do
  let(:latest_metrics_backfill_status) { :finished }

  before do
    create(:batched_background_migration, latest_metrics_backfill_status,
      job_class_name: Ml::CandidateLatestMetric::BACKFILL_MIGRATION, table_name: :ml_candidates,
      column_name: :id, job_arguments: [], gitlab_schema: :gitlab_main_org)
  end
end
