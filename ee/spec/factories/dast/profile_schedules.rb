# frozen_string_literal: true

FactoryBot.define do
  factory :dast_profile_schedule, class: 'Dast::ProfileSchedule' do
    project
    dast_profile { association(:dast_profile, project: project) }
    owner { association(:user) }
    timezone { ActiveSupport::TimeZone.all.map { |tz| tz.tzinfo.identifier }.sample }
    starts_at { Time.now }
    cadence { { unit: %w[day month year week].sample, duration: 1 } }
    active { true }
  end
end
