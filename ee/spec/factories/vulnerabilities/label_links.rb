# frozen_string_literal: true

FactoryBot.define do
  factory :vulnerability_label_link, class: 'Vulnerabilities::LabelLink' do
    vulnerability
    label { association(:label, project: vulnerability.project) }
  end
end
