# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::PiplUserPolicy, feature_category: :compliance_management do
  let(:pipl_user) { build_stubbed(:pipl_user) }
  let(:current_user) { build_stubbed(:user, :admin_bot) }
  let(:enforce_pipl_compliance) { true }

  subject { described_class.new(current_user, pipl_user) }

  before do
    stub_ee_application_setting(enforce_pipl_compliance: enforce_pipl_compliance)
  end

  context 'when the user is the admin bot' do
    it { expect_allowed(:block_pipl_user, :delete_pipl_user) }

    context 'when the enforce_pipl_compliance setting is disabled' do
      let(:enforce_pipl_compliance) { false }

      it { expect_disallowed(:block_pipl_user, :delete_pipl_user) }
    end
  end

  context 'when the user is not an admin' do
    let(:current_user) { build_stubbed(:user) }

    it { expect_disallowed(:block_pipl_user, :delete_pipl_user) }
  end
end
