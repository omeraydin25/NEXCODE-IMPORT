# frozen_string_literal: true

FactoryBot.define do
  factory :pm_published_version, class: 'PackageMetadata::PublishedVersion' do
    purl_type { :npm }
    sequence(:name) { |n| "package-#{n}" }
    version { '1.0.0' }
    published_at { 1.day.ago }
  end
end
