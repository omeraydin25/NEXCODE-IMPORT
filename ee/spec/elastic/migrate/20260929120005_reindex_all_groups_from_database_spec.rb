# frozen_string_literal: true

require 'spec_helper'
require File.expand_path('ee/elastic/migrate/20260929120005_reindex_all_groups_from_database.rb')

RSpec.describe ReindexAllGroupsFromDatabase, :elastic, feature_category: :global_search do
  let(:version) { 20260929120005 }

  describe 'skip_migration?' do
    subject(:skip_migration?) { described_class.new(version).skip_migration? }

    context 'when the instance is GitLab.com' do
      before do
        stub_saas_features(advanced_search: true)
      end

      it { is_expected.to be false }
    end

    context 'when the instance is not GitLab.com' do
      before do
        stub_saas_features(advanced_search: false)
      end

      it { is_expected.to be true }
    end
  end

  include_examples 'migration reindexes all data' do
    let(:objects) { create_list(:group, 3) }
    let(:create_objects_for_query_count) do
      ->(count) { Array.new(count) { create(:group, parent: create(:group, parent: create(:group))) } }
    end

    let(:expected_throttle_delay) { 1.minute }
    let(:expected_batch_size) { 50_000 }
  end
end
