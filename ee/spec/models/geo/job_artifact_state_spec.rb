# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::JobArtifactState, :geo, feature_category: :geo_replication do
  it 'belongs to a job artifact through composite keys, with job_artifact_state as the inverse' do
    is_expected.to belong_to(:job_artifact).class_name('Ci::JobArtifact')
      .with_query_constraints([:job_artifact_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:job_artifact_state)
  end
end
