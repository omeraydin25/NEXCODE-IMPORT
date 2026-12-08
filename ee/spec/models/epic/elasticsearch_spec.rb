# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from epic_spec.rb by topic
  let_it_be(:group) { create(:group) }

  describe 'callbacks' do
    let_it_be(:group) { create(:group) }
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be_with_reload(:child_epic) { create(:epic, group: group, parent: epic, start_date: Date.new(1998, 1, 1), end_date: Date.new(1999, 1, 1)) }
    let_it_be(:another_epic) { create(:epic, group: group) }

    context 'when epic indexing is enabled' do
      before do
        stub_ee_application_setting(elasticsearch_indexing: true)
        Epics::UpdateDatesService.new([epic, another_epic]).execute
        epic.reload
        another_epic.reload
      end

      it 'updates epics in Elasticsearch when the child epic start_date is updated' do
        expect(epic.start_date_sourcing_epic).to eq(child_epic)

        expect(::Elastic::ProcessBookkeepingService).to receive(:track!).with(epic).once
        expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!).with(another_epic)

        child_epic.update!(start_date: child_epic.start_date - 2.days)
      end

      it 'updates epics in Elasticsearch when the child epic end_date is updated' do
        expect(epic.due_date_sourcing_epic).to eq(child_epic)

        expect(::Elastic::ProcessBookkeepingService).to receive(:track!).with(epic).once
        expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!).with(another_epic)

        child_epic.update!(end_date: child_epic.end_date + 2.days)
      end
    end
  end

  describe 'ES related specs' do
    let_it_be(:epic, freeze: false) { create(:epic, group: group) }

    context 'when the group has use_elasticsearch? as true' do
      before do
        allow(group).to receive(:use_elasticsearch?).and_return(true)
      end

      it 'use_elasticsearch? is true' do
        expect(epic).to be_use_elasticsearch
      end

      context 'with elasticsearch enabled' do
        before do
          allow(Gitlab::CurrentSettings.current_application_settings)
            .to receive(:elasticsearch_indexing?).and_return(true)
        end

        it 'calls ::Elastic::ProcessBookkeepingService.track! when the epic is updated' do
          expect(::Elastic::ProcessBookkeepingService).to receive(:track!).once do |*tracked_refs|
            expect(tracked_refs.count).to eq(1)
            expect(tracked_refs[0]).to be_a_kind_of(Epic)
            expect(tracked_refs[0].id).to eq(epic.id)
          end
          epic.update!(title: 'A new title')
        end
      end
    end

    context 'when the group has use_elasticsearch? as false' do
      before do
        allow(group).to receive(:use_elasticsearch?).and_return(false)
      end

      it 'use_elasticsearch? is false' do
        expect(epic).not_to be_use_elasticsearch
      end

      context 'with elasticsearch enabled' do
        before do
          allow(Gitlab::CurrentSettings.current_application_settings)
            .to receive(:elasticsearch_indexing?).and_return(true)
        end

        it 'does not call ::Elastic::ProcessBookkeepingService.track! when the epic is updated' do
          expect(Elastic::ProcessBookkeepingService).not_to receive(:track!).with(*epic)

          epic.update!(title: 'A new title')
        end
      end
    end
  end

  describe '#elastic_reference' do
    let_it_be(:epic) { create(:epic, group: group) }

    it 'returns the string representation for the elasticsearch' do
      expect(epic.elastic_reference).to eq("WorkItem|#{epic.issue_id}|#{epic.es_parent}")
    end
  end

  describe '#es_parent' do
    let_it_be(:epic) { create(:epic, group: group) }

    it 'returns to correct routing id' do
      expect(epic.es_parent).to eq("group_#{group.root_ancestor.id}")
    end
  end
end
