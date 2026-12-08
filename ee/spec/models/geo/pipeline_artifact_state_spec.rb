# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::PipelineArtifactState, :geo, feature_category: :geo_replication do
  describe 'associations' do
    it 'belongs to pipeline_artifact through composite keys, with pipeline_artifact_state as the inverse' do
      is_expected.to belong_to(:pipeline_artifact).class_name('Ci::PipelineArtifact')
        .with_query_constraints([:pipeline_artifact_id, :partition_id]).with_primary_key([:id, :partition_id])
        .inverse_of(:pipeline_artifact_state)
    end
  end
end
