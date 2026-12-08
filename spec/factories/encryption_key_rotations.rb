# frozen_string_literal: true

FactoryBot.define do
  factory :encryption_key_rotation, class: 'Cells::EncryptionKeyRotation' do
    key_family { :db_key_base }
    sequence(:rotation_id) { |n| format('%016x', n) }
  end
end
