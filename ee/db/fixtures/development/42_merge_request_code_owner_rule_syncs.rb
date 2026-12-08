# frozen_string_literal: true

# Seeds merge_request_code_owner_rule_syncs so migrations touching it are exercised by
# db:migrate:multi-version-upgrade. Rows are only written while record_code_owner_rule_syncs is on.
class Gitlab::Seeder::MergeRequestCodeOwnerRuleSyncs # rubocop:disable Style/ClassAndModuleChildren -- seeder convention
  MERGE_REQUESTS_TO_SEED = 3

  def seed!
    rows = MergeRequest.opened.order(:id).limit(MERGE_REQUESTS_TO_SEED).map do |merge_request|
      {
        merge_request_id: merge_request.id,
        project_id: merge_request.target_project_id,
        merge_request_diff_id: merge_request.latest_merge_request_diff_id
      }
    end

    return warn "\nSkipping code owner rule sync seeds: no merge request available" if rows.empty?

    MergeRequests::CodeOwnerRuleSync.insert_all(rows, unique_by: :merge_request_id)
    print '.'
  end
end

Gitlab::Seeder.quiet do
  puts "\nGenerating merge request code owner rule sync data"

  Gitlab::Seeder::MergeRequestCodeOwnerRuleSyncs.new.seed!
rescue StandardError => e
  warn "\nError seeding merge request code owner rule sync data: #{e}"
end
