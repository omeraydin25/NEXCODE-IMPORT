# frozen_string_literal: true

Gitlab::Seeder.quiet do
  now = Time.current

  rows = [
    {
      purl_type: :npm, year: 2025, state: :done, snapshot_until: 1_764_000_000, chunk: 127,
      created_at: 3.days.ago, updated_at: 2.days.ago, completed_at: 2.days.ago
    },
    { purl_type: :npm, year: 2026, state: :loading, snapshot_until: 1_764_000_000, chunk: 0 },
    { purl_type: :pypi, year: 2024, state: :missing, next_retry_at: 6.hours.from_now },
    { purl_type: :pypi, year: 2025, state: :pending }
  ].map do |attributes|
    {
      data_type: :package_versions, snapshot_until: nil, chunk: nil, next_retry_at: nil, completed_at: nil,
      created_at: now, updated_at: now
    }.merge(attributes)
  end

  PackageMetadata::SnapshotYear.insert_all(rows, unique_by: %i[purl_type data_type year])
  print '.'
end
