# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'admin/users/_tabs.html.haml', feature_category: :user_management do
  let_it_be(:admin) { build_stubbed(:admin) }

  before do
    allow(view).to receive_messages(current_user: admin, cohorts_tab_available?: cohorts_tab_available)
    allow(view).to receive(:can?).with(admin, :admin_all_resources).and_return(true)
    render
  end

  context 'when the cohorts tab is available' do
    let(:cohorts_tab_available) { true }

    it 'renders the Cohorts tab' do
      expect(rendered).to have_link(s_('AdminUsers|Cohorts'), href: admin_cohorts_path)
    end
  end

  context 'when the cohorts tab is not available' do
    let(:cohorts_tab_available) { false }

    it 'does not render the Cohorts tab' do
      expect(rendered).to have_no_link(s_('AdminUsers|Cohorts'))
    end
  end
end
