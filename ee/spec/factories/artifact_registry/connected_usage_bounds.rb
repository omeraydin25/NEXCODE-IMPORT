# frozen_string_literal: true

FactoryBot.define do
  factory :artifact_registry_connected_usage_bound, class: 'ArtifactRegistry::ConnectedUsageBound' do
    id { ArtifactRegistry::ConnectedUsageBound::INSTANCE_ROW_ID }
    last_run_started_at { Time.current }
  end
end
