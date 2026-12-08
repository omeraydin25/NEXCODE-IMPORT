# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Ci::Pipeline, feature_category: :continuous_integration do
  it 'has expected permission fields' do
    expected_permissions = [
      :admin_pipeline, :destroy_pipeline, :update_pipeline, :cancel_pipeline
    ]

    expect(described_class).to have_graphql_fields(expected_permissions).only
  end

  describe 'destroyPipeline' do
    include GraphqlHelpers

    let_it_be(:project) { create(:project) }
    let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:user) { create(:user, owner_of: project) }

    it 'resolves from delete_pipeline' do
      expect(resolve_field(:destroy_pipeline, pipeline, current_user: user)).to be(true)
    end

    it 'is false when delete_pipeline is denied' do
      stub_ability(user, pipeline, delete_pipeline: false)

      expect(resolve_field(:destroy_pipeline, pipeline, current_user: user)).to be(false)
    end
  end
end
