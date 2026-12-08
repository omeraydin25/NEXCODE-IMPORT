# frozen_string_literal: true

FactoryBot.define do
  factory :encryption_key_rotation_table, class: 'Cells::EncryptionKeyRotationTable' do
    rotation factory: :encryption_key_rotation
    sequence(:table_name) { |n| "table_#{n}" }
  end
end
