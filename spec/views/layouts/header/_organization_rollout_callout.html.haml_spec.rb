# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'layouts/header/_organization_rollout_callout', feature_category: :organization do
  let(:organization) { build_stubbed(:organization) }
  let(:admin) { build_stubbed(:admin) }

  before do
    allow(view).to receive_messages(
      current_user: admin,
      show_organization_rollout_callout?: true,
      organization_rollout_callout_organization: organization
    )

    render
  end

  it 'renders the dismissible alert' do
    expect(rendered).to have_text(_('Your instance is moving to an organization'))
    expect(rendered).to have_css("[data-feature-id='#{Users::CalloutsHelper::ORGANIZATION_ROLLOUT_CALLOUT}']")
  end

  it 'links to the organization admin settings' do
    expect(rendered).to have_link(
      _('Set up your organization'),
      href: general_organization_admin_settings_path(organization)
    )
  end

  it 'links to the organization documentation' do
    expect(rendered).to have_link(_("Learn what's new"), href: help_page_path('user/organization/_index.md'))
  end
end
