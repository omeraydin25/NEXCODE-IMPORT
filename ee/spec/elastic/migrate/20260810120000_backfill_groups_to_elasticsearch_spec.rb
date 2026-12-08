# frozen_string_literal: true

require 'spec_helper'
require File.expand_path('ee/elastic/migrate/20260810120000_backfill_groups_to_elasticsearch.rb')

RSpec.describe BackfillGroupsToElasticsearch, :elastic, feature_category: :global_search do
  let(:version) { 20260810120000 }

  include_examples 'migration reindexes all data' do
    let(:objects) do
      parent_group = create(:group)
      [
        parent_group,
        create(:group),
        create(:group, parent: parent_group)
      ]
    end

    let(:create_objects_for_query_count) do
      ->(count) { Array.new(count) { create(:group, parent: create(:group, parent: create(:group))) } }
    end

    let(:expected_throttle_delay) { 1.minute }
    let(:expected_batch_size) { 50_000 }
  end
end
