# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::OffsetOptimization, feature_category: :audit_events do
  describe '.paginate_with_offset_optimization' do
    let_it_be(:group) { create(:group) }
    let_it_be(:base_time) { Time.zone.parse('2026-01-15 12:00:00') }
    # created_at is assigned opposite to insertion order so ordering by id
    # alone would return a different page than created_at, id.
    let_it_be(:events) do
      [
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time + 4.days),
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time + 3.days),
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time + 2.days),
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time + 1.day),
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time),
        create(:audit_events_group_audit_event, group_id: group.id, created_at: base_time)
      ]
    end

    let(:scope) { ::AuditEvents::GroupAuditEvent.by_group(group.id) }
    let(:page) { 3 }
    let(:per_page) { 1 }
    let(:sort) { nil }
    let(:params) { { page: page, per_page: per_page, sort: sort } }

    def paginate
      results = nil
      recorder = ActiveRecord::QueryRecorder.new do
        results = described_class.paginate_with_offset_optimization(scope, params).to_a
      end

      [results, recorder]
    end

    it 'uses the index-only-scan query and preserves created_at, id descending order on a later page' do
      results, recorder = paginate

      expect(recorder.log).to include(a_string_matching(/index_only_scan_pagination_cte/))
      expect(results).to eq([events[2]])
    end

    context 'when sort is created_asc' do
      let(:sort) { 'created_asc' }

      it 'uses the index-only-scan query and preserves created_at, id ascending order on a later page' do
        results, recorder = paginate

        expect(recorder.log).to include(a_string_matching(/index_only_scan_pagination_cte/))
        expect(results).to eq([events[3]])
      end
    end

    context 'when created_at ties and id breaks the tie' do
      let(:page) { 5 }

      it 'orders the tied events by id descending' do
        results, = paginate

        expect(results).to eq([events[5]])
      end
    end
  end
end
