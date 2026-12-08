# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PolicyStoreToolCallPreset'], feature_category: :security_policy_management do
  specify do
    expect(described_class).to have_graphql_fields(
      :id, :name, :description, :target, :value, :action, :message, :enabled
    )
  end
end
