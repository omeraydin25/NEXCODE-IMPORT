# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::Status, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

  describe '.for_groups' do
    let_it_be(:group_without_integration) { create(:group) }

    subject(:statuses) { described_class.for_groups([group, group_without_integration]) }

    it 'returns a status for each group with an active integration' do
      expect(statuses.keys).to contain_exactly(group.id)
      expect(statuses[group.id]).to have_attributes(
        group: group, hierarchy: nil, last_sync_status: 'never_run', last_successful_sync_at: nil
      )
    end

    it 'returns nothing for a group with an inactive integration' do
      integration.update!(active: false)

      expect(statuses).to be_empty
    end

    context 'with a hierarchy' do
      let_it_be(:synced_at) { Time.zone.parse('2026-11-20 08:00:00 UTC') }
      let_it_be(:hierarchy) do
        create(:workforce_hierarchy, group: group, integration: integration, last_sync_status: :success,
          last_successful_sync_at: synced_at)
      end

      it 'reports the latest sync of the hierarchy' do
        expect(statuses[group.id]).to have_attributes(
          hierarchy: hierarchy, last_sync_status: 'success', last_successful_sync_at: synced_at
        )
      end
    end

    it 'runs the same number of queries for more groups' do
      control = ActiveRecord::QueryRecorder.new { described_class.for_groups([group]) }
      other_group = create(:workforce_hierarchy).group

      expect { described_class.for_groups([group, other_group]) }.not_to exceed_query_limit(control)
    end
  end

  describe '.people_counts' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy, group: group, integration: integration) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:empty_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:matched_person) { create(:workforce_person, :matched, hierarchy: hierarchy) }
    let_it_be(:unmatched_people) { create_list(:workforce_person, 2, hierarchy: hierarchy) }
    let_it_be(:other_matched_people) { create_list(:workforce_person, 2, :matched, hierarchy: other_hierarchy) }

    let(:hierarchy_ids) { [hierarchy.id, other_hierarchy.id, empty_hierarchy.id] }

    it 'counts the matched and unmatched people of each hierarchy' do
      expect(described_class.people_counts(hierarchy_ids)).to eq(
        hierarchy.id => { matched: 1, unmatched: 2 },
        other_hierarchy.id => { matched: 2, unmatched: 0 },
        empty_hierarchy.id => { matched: 0, unmatched: 0 }
      )
    end

    it 'counts with two queries, whatever the number of hierarchies' do
      recorder = ActiveRecord::QueryRecorder.new { described_class.people_counts(hierarchy_ids) }

      expect(recorder.count).to eq(2)
    end
  end
end
