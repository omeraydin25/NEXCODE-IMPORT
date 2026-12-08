# frozen_string_literal: true

FactoryBot.define do
  factory :vulnerabilities_issue_link, class: 'Vulnerabilities::IssueLink' do
    vulnerability { association(:vulnerability, **{ project: project }.compact) }
    issue { association(:issue, project: vulnerability.project) }

    trait :created do
      link_type { :created }
    end

    trait :related do
      link_type { :related }
    end

    transient do
      project { nil }
    end
  end
end
