# frozen_string_literal: true

FactoryBot.define do
  factory :workforce_sync_defect, class: 'Workforce::SyncDefect' do
    # Forced to :create so build(:workforce_sync_defect) still populates the sharding key,
    # which is copied from the hierarchy before validation.
    association :hierarchy, factory: :workforce_hierarchy, strategy: :create
    subject_kind { :person }
    reason { :duplicate_identifier }
    sequence(:external_xid) { |n| "wd-defect-#{n}" }
  end
end
