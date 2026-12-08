# frozen_string_literal: true

FactoryBot.define do
  factory :ci_unit_test_failure, class: 'Ci::UnitTestFailure' do
    build factory: :ci_build
    unit_test { association(:ci_unit_test, project: build.project) }
    failed_at { Time.current }
  end
end
