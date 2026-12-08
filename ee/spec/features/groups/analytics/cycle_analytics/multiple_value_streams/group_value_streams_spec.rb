# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Multiple value streams', :js, feature_category: :value_stream_management do
  include CycleAnalyticsHelpers

  include_context 'with multiple value streams helpers'

  let_it_be(:group) { create(:group, name: 'CA-test-group') }
  let_it_be(:project) { create(:project, :repository, namespace: group, name: 'Cool fun project') }
  let_it_be(:sub_group) { create(:group, name: 'CA-sub-group', parent: group) }
  let_it_be(:group_label1) { create(:group_label, group: group) }
  let_it_be(:group_label2) { create(:group_label, group: group) }
  let_it_be(:user) do
    create(:user).tap do |u|
      group.add_owner(u)
      project.add_maintainer(u)
    end
  end

  3.times do |i|
    let_it_be(:"issue_#{i}") { create(:issue, title: "New Issue #{i}", project: project, created_at: 2.days.ago) }
  end

  before do
    stub_licensed_features(cycle_analytics_for_groups: true, type_of_work_analytics: true)

    sign_in(user)
  end

  shared_examples 'create group value streams' do
    name = 'group value stream'

    before do
      select_group(group)
    end

    it_behaves_like 'create a value stream', name
    it_behaves_like 'update a value stream', name
    it_behaves_like 'delete a value stream', name
  end

  context 'with a value stream' do
    context 'with an aggregation created' do
      before do
        create_value_stream_aggregation(group)
        create_value_stream_aggregation(sub_group)

        # ensure we have a value stream already available
        create(:cycle_analytics_value_stream, namespace: group, name: 'default')
        create(:cycle_analytics_value_stream, namespace: sub_group, name: 'default')
      end

      it_behaves_like 'create group value streams'
    end
  end
end
