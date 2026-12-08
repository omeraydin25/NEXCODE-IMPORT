# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/issuable/_sidebar.html.haml' do
  let_it_be(:user) { create(:user) }

  subject(:rendered) do
    render 'shared/issuable/sidebar', issuable_sidebar: IssueSerializer.new(current_user: user)
      .represent(issuable, serializer: 'sidebar'), assignees: []
  end

  context 'with project in a group' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:issue) { create(:issue, project: project) }
    let_it_be(:incident) { create(:incident, project: project) }

    before do
      assign(:project, project)
    end

    context 'for issuable that supports escalations' do
      let(:issuable) { incident }

      it 'shows escalation policy dropdown' do
        expect(rendered).to have_css('[data-testid="escalation_status_container"]')
      end
    end

    context 'when rendered in the detail layout' do
      let(:issuable) { incident }

      subject(:rendered) do
        render 'shared/issuable/sidebar', issuable_sidebar: IssueSerializer.new(current_user: user)
          .represent(issuable, serializer: 'sidebar'), assignees: [], in_detail_layout: true
      end

      it 'renders a sidebar that does not auto-collapse or toggle' do
        expect(rendered).to have_css('[data-testid="issuable-sidebar"].issuable-sidebar-in-detail-layout')
        expect(rendered).not_to have_css('[data-auto-collapse]')
        expect(rendered).not_to have_css('.js-sidebar-toggle')
      end

      it 'does not render a second complementary landmark inside the layout sidebar' do
        expect(rendered).to have_css('div[data-testid="issuable-sidebar"]')
        expect(rendered).not_to have_css('aside')
        expect(rendered).not_to have_css('[data-testid="issuable-sidebar"][aria-label]')
      end

      it 'renders the sidebar content without the legacy right sidebar wrappers' do
        expect(rendered).to have_css('.issuable-sidebar.issuable-sidebar-in-detail-layout > form.issuable-context-form')
        expect(rendered).not_to have_css('.right-sidebar')
        expect(rendered).not_to have_css('.js-right-sidebar')
      end
    end

    context 'for issuable that does not support escalations' do
      let(:issuable) { issue }

      it 'does not show escalation policy dropdown' do
        expect(rendered).not_to have_css('[data-testid="escalation_status_container"]')
      end
    end

    context 'for crm contacts widget' do
      let(:issuable) { issue }

      context 'without permission' do
        it 'is expected not to be shown' do
          create(:contact, group: group)

          expect(rendered).not_to have_css('.js-sidebar-crm-contacts-root')
        end
      end

      context 'without contacts' do
        it 'is expected not to be shown' do
          group.add_developer(user)

          expect(rendered).not_to have_css('.js-sidebar-crm-contacts-root')
        end
      end

      context 'with permission and contacts' do
        it 'is expected to be shown' do
          create(:contact, group: group)
          group.add_developer(user)

          expect(rendered).to have_css('.js-sidebar-crm-contacts-root')
        end
      end
    end
  end
end
