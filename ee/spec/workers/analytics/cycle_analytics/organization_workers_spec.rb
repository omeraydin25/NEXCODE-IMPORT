# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'VSA per organization workers', feature_category: :value_stream_management do
  let_it_be(:organization) { create(:organization) }

  [
    Analytics::CycleAnalytics::OrganizationConsistencyWorker,
    Analytics::CycleAnalytics::OrganizationIncrementalWorker,
    Analytics::CycleAnalytics::OrganizationReaggregationWorker
  ].each do |worker_class|
    describe worker_class do
      it 'does nothing' do
        expect(Analytics::CycleAnalytics::Aggregation).not_to receive(:load_batch)

        worker_class.new.perform(organization.id)
      end
    end
  end
end
