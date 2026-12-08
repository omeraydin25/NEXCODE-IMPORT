# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['NamespaceSidebar'], feature_category: :navigation do
  include GraphqlHelpers

  let(:fields) do
    %i[open_issues_count open_merge_requests_count open_epics_count open_work_items_count]
  end

  specify { expect(described_class).to have_graphql_fields(fields) }

  describe '#open_epics_count' do
    let_it_be(:user) { create(:user) }

    context 'when namespace is a Group' do
      let_it_be(:group) { create(:group) }

      it 'delegates to Groups::EpicsCountService with fast_timeout' do
        service = instance_double(Groups::EpicsCountService, count: 5)
        expect(Groups::EpicsCountService)
          .to receive(:new).with(group, user, fast_timeout: true).and_return(service)

        expect(resolve_field(:open_epics_count, group, current_user: user)).to eq(5)
      end

      it 'returns nil when the query times out' do
        service = instance_double(Groups::EpicsCountService)
        allow(Groups::EpicsCountService)
          .to receive(:new).with(group, user, fast_timeout: true).and_return(service)
        allow(service).to receive(:count).and_raise(ActiveRecord::QueryCanceled)

        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
          an_instance_of(ActiveRecord::QueryCanceled),
          group_id: group.id,
          query: 'group_sidebar_epics_count'
        )

        expect(resolve_field(:open_epics_count, group, current_user: user)).to be_nil
      end

      context 'when group_sidebar_mr_and_epic_counts_fast_timeout is disabled' do
        before do
          stub_feature_flags(group_sidebar_mr_and_epic_counts_fast_timeout: false)
        end

        it 'delegates to Groups::EpicsCountService without fast_timeout' do
          service = instance_double(Groups::EpicsCountService, count: 5)
          expect(Groups::EpicsCountService)
            .to receive(:new).with(group, user, fast_timeout: false).and_return(service)

          expect(resolve_field(:open_epics_count, group, current_user: user)).to eq(5)
        end

        it 'returns nil when the query times out' do
          service = instance_double(Groups::EpicsCountService)
          allow(Groups::EpicsCountService)
            .to receive(:new).with(group, user, fast_timeout: false).and_return(service)
          allow(service).to receive(:count).and_raise(ActiveRecord::QueryCanceled)

          expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
            an_instance_of(ActiveRecord::QueryCanceled),
            group_id: group.id,
            query: 'group_sidebar_epics_count'
          )

          expect(resolve_field(:open_epics_count, group, current_user: user)).to be_nil
        end
      end
    end

    context 'when namespace is a ProjectNamespace' do
      let_it_be(:project) { create(:project) }

      it 'returns nil' do
        expect(resolve_field(:open_epics_count, project.project_namespace, current_user: user)).to be_nil
      end
    end
  end
end
