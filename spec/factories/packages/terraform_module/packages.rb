# frozen_string_literal: true

FactoryBot.define do
  factory :terraform_module_package, class: 'Packages::TerraformModule::Package', parent: :package do
    sequence(:name) { |n| "module-#{n}/system" }
    version { '1.0.0' }
    package_type { :terraform_module }

    transient do
      without_package_files { false }
    end

    package_files do
      if without_package_files
        []
      else
        [association(:package_file, :terraform_module, package: instance)]
      end
    end

    trait :with_build do
      build_infos do
        [association(:package_build_info, :with_pipeline, package: instance)]
      end
    end

    trait :with_metadatum do
      terraform_module_metadatum do
        association(:terraform_module_metadatum, package: instance)
      end
    end
  end
end
