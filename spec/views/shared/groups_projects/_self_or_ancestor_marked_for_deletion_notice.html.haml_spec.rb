# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/groups_projects/_self_or_ancestor_marked_for_deletion_notice.html.haml',
  feature_category: :groups_and_projects do
  let_it_be(:context) { build_stubbed(:group) }

  let(:action) { nil }

  before do
    allow(view).to receive_messages(
      deletion_in_progress_or_scheduled_in_hierarchy_chain?: true,
      self_or_ancestors_deletion_in_progress_or_scheduled_message: 'sample message',
      deletion_scheduled_banner_action: action
    )
  end

  it 'renders the message with no action for people who cannot restore', :aggregate_failures do
    render 'shared/groups_projects/self_or_ancestor_marked_for_deletion_notice', context: context

    expect(rendered).to have_css('.gl-alert-warning', text: 'sample message')
    expect(rendered).to have_no_css('.gl-alert-actions')
  end

  context 'when the user can restore' do
    let(:action) { { text: 'Restore group', path: '/groups/acme/-/edit#restore-settings' } }

    it 'renders the action as the alert button', :aggregate_failures do
      render 'shared/groups_projects/self_or_ancestor_marked_for_deletion_notice', context: context

      expect(rendered).to have_css('.gl-alert-actions a.gl-alert-action.btn-default', text: 'Restore group')
      expect(rendered).to have_link('Restore group', href: '/groups/acme/-/edit#restore-settings')
    end
  end
end
