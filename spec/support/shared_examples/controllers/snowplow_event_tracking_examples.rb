# frozen_string_literal: true

#
# Requires a context containing:
# - subject
# - category
# - action
# - namespace
# Optionally, the context can contain:
# - project
# - property
# - user
# - label
# - **extra

# Pass `feature_flag_name:` to check that disabling the flag prevents event emission.
RSpec.shared_examples 'Snowplow event tracking' do |overrides: {}, feature_flag_name: nil|
  let(:extra) { {} }

  it 'is not emitted when the feature flag is disabled', if: feature_flag_name do
    stub_feature_flags(feature_flag_name => false)

    subject

    expect_no_snowplow_event(category: category, action: action)
  end

  it 'is emitted' do
    params = {
      category: category,
      action: action,
      namespace: namespace,
      user: try(:user),
      project: try(:project),
      label: try(:label),
      property: try(:property),
      context: try(:context)
    }.merge(overrides).compact.merge(extra)

    subject

    expect_snowplow_event(**params)
  end
end

RSpec.shared_examples 'Snowplow event tracking with RedisHLL context' do |overrides: {}, feature_flag_name: nil|
  it_behaves_like 'Snowplow event tracking', overrides: overrides, feature_flag_name: feature_flag_name do
    let(:context) do
      event = try(:property) || action
      [Gitlab::Tracking::ServicePingContext.new(data_source: :redis_hll, event: event).to_context.to_json]
    end
  end
end

RSpec.shared_examples 'Snowplow event tracking with Redis context' do |overrides: {}, feature_flag_name: nil|
  it_behaves_like 'Snowplow event tracking', overrides: overrides, feature_flag_name: feature_flag_name do
    let(:context) do
      key_path = try(:label) || action
      [Gitlab::Usage::MetricDefinition.context_for(key_path).to_context.to_json]
    end
  end
end
