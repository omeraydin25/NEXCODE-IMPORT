# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Govern::SettingsPreviewType, feature_category: :security_policy_management do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('GovernSettingsPreview') }

  specify do
    expect(described_class)
      .to have_graphql_fields(:settings, :incomplete_policy_ids, :undecided_policy_ids, :error).only
  end

  it 'resolves the settings to the previews of the result' do
    preview = instance_double(::Govern::PolicyEngine::PreviewService::Preview)
    result = ::Govern::PolicyEngine::PreviewService::Result.new(previews: { 'project.settings.visibility' => preview })

    expect(resolve_field(:settings, result)).to eq([preview])
  end
end
