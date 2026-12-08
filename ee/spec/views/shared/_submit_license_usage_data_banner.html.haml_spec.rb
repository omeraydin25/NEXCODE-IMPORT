# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/submit_license_usage_data_banner', feature_category: :plan_provisioning do
  using RSpec::Parameterized::TableSyntax

  let(:billable_usage_export_available) { false }

  subject(:alert) { view.content_for(:page_level_alert) }

  before do
    allow(view).to receive(:current_user).and_return(build_stubbed(:admin))
    allow_next_instance_of(Gitlab::Licenses::SubmitLicenseUsageDataBanner) do |banner|
      allow(banner).to receive_messages(
        display?: true,
        dismissable?: true,
        title: 'Report your license usage data to GitLab',
        body: 'Banner body',
        billable_usage_export_available?: billable_usage_export_available
      )
    end

    render partial: 'shared/submit_license_usage_data_banner'
  end

  where(:billable_usage_export_available, :label, :path, :other_label) do
    false | 'Export license usage file' | -> { admin_license_usage_export_path(format: :csv) } | 'Export usage report'
    true  | 'Export usage report' | -> { billable_usage_admin_subscription_path } | 'Export license usage file'
  end

  with_them do
    it 'links to the matching export and not the other one' do
      expect(alert).to have_link(label, href: instance_exec(&path))
      expect(alert).to have_no_link(other_label)
    end
  end

  it 'links to the new license upload' do
    expect(alert).to have_link(
      s_('SubscriptionBanner|Upload new license'),
      href: general_admin_application_settings_path
    )
  end
end
