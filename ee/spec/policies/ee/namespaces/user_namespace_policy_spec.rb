# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::UserNamespacePolicy, feature_category: :groups_and_projects do
  let(:owner) { build_stubbed(:user) }
  let(:namespace) { build_stubbed(:namespace, owner: owner) }
  let(:permissions) do
    %i[read_billable_member read_compute_minutes read_gitlab_subscription admin_compliance_framework]
  end

  subject { described_class.new(current_user, namespace) }

  before do
    stub_licensed_features(custom_compliance_frameworks: true)
  end

  context 'when the user owns the namespace' do
    let(:current_user) { owner }

    it { expect_allowed(*permissions) }

    context 'when custom compliance frameworks are not licensed' do
      before do
        stub_licensed_features(custom_compliance_frameworks: false)
      end

      it { expect_disallowed(:admin_compliance_framework) }
    end
  end

  context 'when the user is an admin' do
    let(:current_user) { build_stubbed(:admin) }

    it { expect_disallowed(*permissions) }

    context 'with admin mode enabled', :enable_admin_mode do
      it { expect_allowed(*permissions) }
    end
  end

  context 'when the user does not own the namespace' do
    let(:current_user) { build_stubbed(:user) }

    it { expect_disallowed(*permissions) }
  end

  it_behaves_like 'update namespace limit policy'
end
