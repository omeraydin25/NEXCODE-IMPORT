# frozen_string_literal: true

FactoryBot.define do
  factory :software_license_policy, class: 'SoftwareLicensePolicy' do
    classification { :allowed }
    project { approval_policy_rule&.security_policy&.project || association(:project) }
    approval_policy_rule do
      configuration_project = association(:project)
      configuration = association(
        :security_orchestration_policy_configuration,
        project: configuration_project,
        security_policy_management_project: configuration_project
      )

      association(
        :approval_policy_rule,
        security_policy: association(:security_policy, security_orchestration_policy_configuration: configuration)
      )
    end
    software_license_spdx_identifier { 'MIT' }
    custom_software_license { nil }

    trait :allowed do
      classification { :allowed }
    end

    trait :denied do
      classification { :denied }
    end

    trait :with_apache_license do
      software_license_spdx_identifier { 'Apache-2.0' }
    end

    trait :with_mit_license do
      software_license_spdx_identifier { 'MIT' }
    end
  end
end
