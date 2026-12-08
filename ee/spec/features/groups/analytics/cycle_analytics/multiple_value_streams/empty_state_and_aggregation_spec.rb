# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Multiple value streams', :js, feature_category: :value_stream_management do
  include CycleAnalyticsHelpers

  include_context 'with multiple value streams helpers'

  let_it_be(:group) { create(:group, name: 'CA-test-group') }
  let_it_be(:project) { create(:project, :repository, namespace: group, name: 'Cool fun project') }
  let_it_be(:user) do
    create(:user).tap do |u|
      group.add_owner(u)
      project.add_maintainer(u)
    end
  end

  let(:empty_state_selector) { '[data-testid="vsa-empty-state"]' }

  3.times do |i|
    let_it_be(:"issue_#{i}") { create(:issue, title: "New Issue #{i}", project: project, created_at: 2.days.ago) }
  end

  before do
    stub_licensed_features(cycle_analytics_for_groups: true, type_of_work_analytics: true)

    sign_in(user)
  end

  def reload_value_stream
    click_button _('Reload page')
  end

  shared_examples 'empty state' do
    it 'renders the empty state' do
      expect(page).to have_text(s_('CycleAnalytics|Custom value streams to measure your DevSecOps lifecycle'))
    end
  end

  context 'without a value stream' do
    before do
      select_group(group, empty_state_selector)
    end

    context 'when `New value stream` button is selected' do
      before do
        find_by_testid('create-value-stream-button').click
      end

      it 'navigates to the `New value stream` settings page' do
        expect(page).to have_current_path(new_group_analytics_cycle_analytics_value_stream_path(group))
        expect(page).to have_text('New value stream')
      end

      context 'when `Cancel` link button is selected' do
        before do
          click_cancel_button
        end

        it_behaves_like 'empty state'
      end
    end
  end

  context 'with a value stream' do
    context 'without an aggregation created' do
      before do
        create(:cycle_analytics_value_stream, namespace: group, name: 'default')
        select_group(group)
      end

      it 'displays the value stream once an aggregation is run' do
        create_value_stream_aggregation(group)

        reload_value_stream

        expect(page).not_to have_button(_('Reload page'))
        expect(page).to have_text('Last updated less than a minute ago')
      end
    end
  end
end
