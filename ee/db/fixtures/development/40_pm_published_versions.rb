# frozen_string_literal: true

Gitlab::Seeder.quiet do
  now = Time.current

  versions = [
    { purl_type: :npm, name: 'lodash', version: '4.17.20', published_at: 700.days.ago },
    { purl_type: :npm, name: 'lodash', version: '4.17.21', published_at: 2.days.ago },
    { purl_type: :npm, name: '@babel/core', version: '7.26.0', published_at: 30.days.ago },
    { purl_type: :pypi, name: 'requests', version: '2.32.3', published_at: 1.day.ago },
    { purl_type: :pypi, name: 'requests', version: '2.32.4', published_at: 400.days.ago },
    { purl_type: :maven, name: 'org.apache.logging.log4j/log4j-core', version: '2.24.3', published_at: nil },
    { purl_type: :gem, name: 'rails', version: '8.0.5', published_at: 10.days.ago }
  ].map { |attributes| PackageMetadata::PublishedVersion.new(**attributes, created_at: now, updated_at: now) }

  PackageMetadata::PublishedVersion.bulk_upsert!(versions, unique_by: %i[purl_type name version])
  print '.'
end
