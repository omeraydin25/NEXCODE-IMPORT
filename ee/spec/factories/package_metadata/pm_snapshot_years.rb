# frozen_string_literal: true

FactoryBot.define do
  factory :pm_snapshot_year, class: 'PackageMetadata::SnapshotYear' do
    purl_type { :npm }
    data_type { :package_versions }
    sequence(:year, 2000)
  end
end
