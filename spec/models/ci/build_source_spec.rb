# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::BuildSource, feature_category: :continuous_integration do
  it 'belongs to a job through composite keys' do
    is_expected.to belong_to(:job).class_name('Ci::Processable').inverse_of(:job_source)
      .with_query_constraints([:build_id, :partition_id]).with_primary_key([:id, :partition_id])
  end

  describe 'validation' do
    it { is_expected.to validate_presence_of(:job) }
  end
end
