# frozen_string_literal: true

FactoryBot.define do
  # The value object the policy-platform client returns, which the engine and
  # the settings gate work with. It has no table, so it is only ever built.
  factory :policy_platform_policy, class: '::Govern::PolicyPlatform::Policy' do
    skip_create
    initialize_with { new(**attributes) }

    name { "organizations/#{SecureRandom.uuid}/policies/#{SecureRandom.uuid}" }
    sequence(:display_name) { |n| "Policy #{n}" }
    description { nil }
    owner_namespace_id { nil }
    trigger_key { ::Govern::PolicyPlatform::Vocabulary::Triggers::PROJECT_SETTINGS_CHANGE_REQUESTED }
    mode { ::Govern::PolicyPlatform::Vocabulary::MODE_WARN }
    lifecycle_state { ::Govern::PolicyPlatform::Vocabulary::LIFECYCLE_STATE_ACTIVE }
    rules { [] }
    actions { [] }
    policy_scope { nil }
    scope_rego { nil }
    scope_dimensions { [] }
    policy_rego { nil }
    violation_details { [] }
    version { 1 }
    etag { version.to_s }
    create_time { Time.current }
    update_time { Time.current }
    delete_time { nil }
  end
end
