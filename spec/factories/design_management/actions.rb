# frozen_string_literal: true

FactoryBot.define do
  factory :design_action, class: 'DesignManagement::Action' do
    design
    version { association(:design_version, issue: design.issue) }
    event { :creation }

    trait :with_image_v432x230 do
      image_v432x230 { fixture_file_upload('spec/fixtures/dk.png') }
    end
  end
end
