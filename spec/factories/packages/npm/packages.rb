# frozen_string_literal: true

FactoryBot.define do
  factory :npm_package, class: 'Packages::Npm::Package', parent: :package do
    sequence(:name) { |n| "@#{project.root_namespace.path}/package-#{n}" }
    sequence(:version) { |n| "1.0.#{n}" }
    package_type { :npm }

    package_files do
      [association(:package_file, :npm, package: instance)]
    end

    trait :with_build do
      build_infos do
        [association(:package_build_info, :with_pipeline, package: instance)]
      end
    end
  end
end
