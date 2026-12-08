# frozen_string_literal: true

# Expects `resolved_project`. Indexes one vulnerability resolved through a merged AI workflow merge request
# and one resolved without, both on 2026-10-15.
RSpec.shared_context 'with vulnerabilities resolved by AI and by a human' do
  let_it_be(:resolved_at) { Time.utc(2026, 10, 15) }

  let_it_be(:ai_resolved_vulnerability) do
    create(:vulnerability, :with_finding, :resolved, project: resolved_project,
      detected_at: resolved_at - 5.days, resolved_at: resolved_at).tap do |vulnerability|
      merge_request = create(:merge_request, :merged, source_project: resolved_project, source_branch: 'ai-fix')
      create(:vulnerabilities_merge_request_link, vulnerability: vulnerability, merge_request: merge_request,
        source: :ai_workflow)
    end
  end

  let_it_be(:human_resolved_vulnerability) do
    create(:vulnerability, :with_finding, :resolved, project: resolved_project,
      detected_at: resolved_at - 5.days, resolved_at: resolved_at)
  end

  before do
    set_elasticsearch_migration_to(:backfill_merge_request_statuses_in_vulnerabilities)

    Elastic::ProcessBookkeepingService.track!(ai_resolved_vulnerability, human_resolved_vulnerability)
    ensure_elasticsearch_index!
  end
end
