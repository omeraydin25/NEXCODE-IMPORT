# frozen_string_literal: true

FactoryBot.define do
  factory :organization_linked_group, class: 'Organizations::LinkedGroup' do
    organization
    # rubocop:disable Gitlab/AvoidDefaultOrganization -- linked groups come from the default organization
    group do
      association(:group, organization: Organizations::Organization.default_organization ||
        association(:organization, :default, strategy: :create))
    end
    # rubocop:enable Gitlab/AvoidDefaultOrganization
  end
end
