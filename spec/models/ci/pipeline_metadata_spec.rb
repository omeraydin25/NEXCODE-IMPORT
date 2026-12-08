# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::PipelineMetadata, feature_category: :pipeline_composition do
  it { is_expected.to belong_to(:project) }

  it 'belongs to a pipeline through composite keys, as the inverse of its pipeline_metadata' do
    is_expected.to belong_to(:pipeline).class_name('Ci::Pipeline')
      .with_query_constraints([:pipeline_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:pipeline_metadata)
  end

  describe 'validations' do
    it { is_expected.to validate_length_of(:name).is_at_least(1).is_at_most(255) }
    it { is_expected.to validate_presence_of(:project) }
    it { is_expected.to validate_presence_of(:pipeline) }

    it 'defines a prefixed auto_cancel_on_new_commit enum of conservative, interruptible and none' do
      is_expected.to define_enum_for(
        :auto_cancel_on_new_commit
      ).with_values(
        conservative: 0, interruptible: 1, none: 2
      ).with_prefix
    end

    it 'defines a prefixed auto_cancel_on_job_failure enum of none and all' do
      is_expected.to define_enum_for(
        :auto_cancel_on_job_failure
      ).with_values(
        none: 0, all: 1
      ).with_prefix
    end
  end
end
