# frozen_string_literal: true

FactoryBot.define do
  factory :test_report, class: 'RequirementsManagement::TestReport' do
    author
    requirement_issue factory: :requirement
    build { association(:ci_build, project: requirement_issue.project) }
    state { :passed }
  end
end
