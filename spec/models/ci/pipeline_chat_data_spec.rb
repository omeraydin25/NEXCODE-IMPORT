# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::PipelineChatData, feature_category: :continuous_integration do
  it { is_expected.to belong_to(:chat_name) }

  it 'belongs to a pipeline through composite keys, as the inverse of its chat_data' do
    is_expected.to belong_to(:pipeline).class_name('Ci::Pipeline')
      .with_query_constraints([:pipeline_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:chat_data)
  end

  it { is_expected.to validate_presence_of(:pipeline_id) }
  it { is_expected.to validate_presence_of(:chat_name_id) }
  it { is_expected.to validate_presence_of(:response_url) }
  it { is_expected.to validate_length_of(:channel_xid).is_at_most(255) }
  it { is_expected.to validate_length_of(:thread_ts).is_at_most(255) }
  it { is_expected.to validate_length_of(:chat_input).is_at_most(500) }
end
