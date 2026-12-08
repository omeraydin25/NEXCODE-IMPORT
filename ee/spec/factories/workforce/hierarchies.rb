# frozen_string_literal: true

FactoryBot.define do
  factory :workforce_hierarchy, class: 'Workforce::Hierarchy' do
    # The tenant is the root group on GitLab.com and the organization everywhere else.
    association :group, factory: :group, strategy: :create
    integration { association(:workday_integration, group: group) }

    trait :instance_level do
      group { nil }
      organization { association(:common_organization) }
      integration { association(:workday_integration, group: nil, organization: organization, strategy: :build) }

      # The Workday integration is group-level only until the instance-level one is added in
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/638894, so it is saved without validation.
      before(:create) do |hierarchy|
        hierarchy.integration.save!(validate: false)
      end
    end
  end
end
