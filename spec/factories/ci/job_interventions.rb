# frozen_string_literal: true

FactoryBot.define do
  factory :ci_job_intervention, class: 'Ci::JobIntervention' do
    build { association :ci_build }
    partition_id { build.partition_id }
    project_id { build.project_id }

    trait :canceled do
      user { association :user }
      canceled_at { Time.current }
      cancellation_reason { :user_canceled }
    end

    trait :auto_canceled do
      canceled_at { Time.current }
      auto_canceled_by { association :ci_pipeline }
      auto_canceled_by_partition_id { auto_canceled_by.partition_id }
      cancellation_reason { :auto_canceled }
    end

    trait :timeout do
      canceled_at { Time.current }
      cancellation_reason { :timeout }
    end

    trait :erased do
      erased_by { association :user }
      erased_at { Time.current }
    end
  end
end
