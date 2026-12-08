# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Workloads::VariableInclusions, feature_category: :continuous_integration do
  it { is_expected.to belong_to(:project) }

  it 'belongs to a workload through composite keys, as the inverse of its variable_inclusions' do
    is_expected.to belong_to(:workload).class_name('Ci::Workloads::Workload')
      .with_query_constraints([:workload_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:variable_inclusions)
  end

  it { is_expected.to validate_presence_of(:project) }
  it { is_expected.to validate_presence_of(:variable_name) }
  it { is_expected.to validate_length_of(:variable_name).is_at_most(255) }
end
