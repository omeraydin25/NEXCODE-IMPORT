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

  shared_examples 'create sub group value streams' do
    name = 'sub group value stream'

    before do
      select_group(sub_group)
    end

    # Sub-groups use the same form as groups, so this doesn't repeat the group examples.
    # It covers what differs: the sub-group's routes, saving, and labels inherited from the parent group.
    it 'can create and update a value stream, and cancel both forms' do
      sub_group_vsa_path = group_analytics_cycle_analytics_path(sub_group)

      toggle_value_stream_dropdown
      find_by_testid('create-value-stream-option').click
      click_cancel_button

      expect(page).to have_current_path(sub_group_vsa_path, ignore_query: true)

      toggle_value_stream_dropdown
      find_by_testid('create-value-stream-option').click

      add_custom_label_stage_to_form
      save_value_stream(name)

      expect_successful_save(name)
      expect(path_nav_elem).to have_text("Cool custom label stage - name")

      edited_name = "Edited #{name}"
      click_edit_button
      fill_in 'create-value-stream-name', with: edited_name
      click_save_value_stream_button

      expect_successful_update(edited_name)

      click_edit_button
      click_cancel_button

      expect(page).to have_current_path(sub_group_vsa_path, ignore_query: true)
      expect(page).to have_text(edited_name)
    end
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

      it_behaves_like 'create sub group value streams'
    end
  end
end
