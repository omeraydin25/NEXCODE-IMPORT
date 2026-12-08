# frozen_string_literal: true

require 'spec_helper'

# Role grants come from the role YAML and are covered by ee/spec/lib/authz/role_definitions_spec.rb.
# This spec covers what the policy adds: the licence, SaaS and flag prevents and the delegation to the tenant group.
RSpec.describe Workforce::HierarchyPolicy, feature_category: :value_stream_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }

  let(:hierarchy) { build_stubbed(:workforce_hierarchy, group: group) }

  subject(:policy) { described_class.new(user, hierarchy) }

  describe 'licensed feature' do
    let_it_be(:group) { create(:group, maintainers: user) }

    where(:licensed, :saas, :allowed) do
      true  | true  | true
      false | true  | false
      true  | false | false
    end

    with_them do
      before do
        stub_feature_flags(workforce_unit_filter: true)
        stub_licensed_features(workforce_hierarchies: licensed)
        stub_saas_features(workforce_hierarchies: saas)
      end

      it 'requires the licensed feature on GitLab.com' do
        allowed ? expect_allowed(:read_workforce_hierarchy) : expect_disallowed(:read_workforce_hierarchy)
      end
    end
  end

  describe 'namespace plan', :saas do
    let(:group) { create(:group_with_plan, plan: plan) }

    before do
      enable_namespace_license_check!
      group.add_maintainer(user)
      stub_licensed_features(workforce_hierarchies: true)
      stub_saas_features(workforce_hierarchies: true)
      stub_feature_flags(workforce_unit_filter: true)
    end

    context 'with an Ultimate tenant' do
      let(:plan) { :ultimate_plan }

      it { expect_allowed(:read_workforce_hierarchy) }
    end

    %i[free_plan premium_plan].each do |tenant_plan|
      context "with a #{tenant_plan} tenant" do
        let(:plan) { tenant_plan }

        it { expect_disallowed(:read_workforce_hierarchy) }
      end
    end
  end

  describe 'feature flag' do
    let_it_be(:group) { create(:group, maintainers: user) }

    where(:flag_actor, :allowed) do
      :user  | true
      :group | true
      nil    | false
    end

    with_them do
      before do
        stub_licensed_features(workforce_hierarchies: true)
        stub_saas_features(workforce_hierarchies: true)
        stub_feature_flags(workforce_unit_filter: false)
        stub_feature_flags(workforce_unit_filter: user) if flag_actor == :user
        stub_feature_flags(workforce_unit_filter: group) if flag_actor == :group
      end

      it 'applies the flag gate for the user or the tenant root group' do
        allowed ? expect_allowed(:read_workforce_hierarchy) : expect_disallowed(:read_workforce_hierarchy)
      end
    end
  end

  describe 'delegation to the tenant group' do
    let_it_be(:group) { create(:group) }

    before do
      stub_licensed_features(workforce_hierarchies: true)
      stub_saas_features(workforce_hierarchies: true)
      stub_feature_flags(workforce_unit_filter: true)
    end

    it { expect(described_class).to delegate_to(GroupPolicy) }

    context 'with an admin' do
      let(:user) { create(:admin) }

      it 'allows the admin in admin mode', :enable_admin_mode do
        expect_allowed(:read_workforce_hierarchy)
      end

      it 'denies the admin outside admin mode' do
        expect_disallowed(:read_workforce_hierarchy)
      end
    end

    context 'with an auditor' do
      let(:user) { create(:auditor) }

      it 'denies the auditor' do
        expect_disallowed(:read_workforce_hierarchy)
      end
    end
  end
end
