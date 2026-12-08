# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::FrameworkPolicy, feature_category: :compliance_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }

  let_it_be_with_refind(:framework) { create(:compliance_framework, namespace: group) }

  let(:licensed_compliance_features) do
    {
      custom_compliance_frameworks: true,
      evaluate_group_level_compliance_pipeline: true,
      group_level_compliance_adherence_report: true
    }
  end

  subject { described_class.new(user, framework) }

  it { is_expected.to delegate_to(GroupPolicy) }

  shared_examples 'full access to compliance framework administration' do
    it 'allows all framework permissions' do
      expect_allowed(:admin_compliance_framework, :read_compliance_framework, :read_compliance_adherence_report,
        :read_compliance_pipeline_configuration, :update_compliance_pipeline_configuration)
    end
  end

  shared_examples 'framework administration without pipeline configuration' do
    it 'allows framework administration only', :aggregate_failures do
      expect_allowed(:admin_compliance_framework, :read_compliance_framework, :read_compliance_adherence_report)
      expect_disallowed(:read_compliance_pipeline_configuration, :update_compliance_pipeline_configuration)
    end
  end

  shared_examples 'read only access to compliance framework' do
    it 'allows reading only', :aggregate_failures do
      expect_allowed(:read_compliance_framework, :read_compliance_adherence_report)
      expect_disallowed(:admin_compliance_framework, :read_compliance_pipeline_configuration,
        :update_compliance_pipeline_configuration)
    end
  end

  shared_examples 'no access to compliance framework administration' do
    it 'disallows all framework permissions' do
      expect_disallowed(:admin_compliance_framework, :read_compliance_framework, :read_compliance_adherence_report,
        :read_compliance_pipeline_configuration, :update_compliance_pipeline_configuration)
    end
  end

  context 'when the feature is licensed' do
    before do
      stub_licensed_features(licensed_compliance_features)
    end

    context 'when the user is a group owner' do
      before_all do
        group.add_owner(user)
      end

      it_behaves_like 'full access to compliance framework administration'
    end

    context 'when the user is a group security manager' do
      let_it_be(:user) { create(:user) }

      before_all do
        group.add_member(user, Gitlab::Access::SECURITY_MANAGER)
      end

      it_behaves_like 'framework administration without pipeline configuration'
    end

    context 'when the user is not a member of the namespace' do
      let_it_be(:user) { create(:user) }

      it_behaves_like 'no access to compliance framework administration'

      context 'when the user can administer compliance frameworks' do
        before do
          stub_permissions(admin_compliance_framework: true)
        end

        it { expect_allowed(:read_compliance_framework, :read_compliance_adherence_report) }
      end
    end

    context 'when the user is an admin', :enable_admin_mode do
      let(:user) { build(:admin) }

      it_behaves_like 'full access to compliance framework administration'
    end

    context 'when the user is a guest with the admin_compliance_framework custom permission' do
      let_it_be(:user) { create(:user) }
      let_it_be(:member_role) do
        create(:member_role, :guest, :admin_compliance_framework, namespace: group)
      end

      let_it_be(:member) do
        create(:group_member, :guest, group: group, user: user, member_role: member_role)
      end

      context 'when the custom_roles feature is disabled' do
        it_behaves_like 'read only access to compliance framework'
      end

      context 'when the custom_roles feature is enabled' do
        before do
          stub_licensed_features(licensed_compliance_features.merge(custom_roles: true))
        end

        it_behaves_like 'framework administration without pipeline configuration'
      end
    end

    context 'when the user is a developer of the root group' do
      let_it_be(:user) { create(:user) }

      before_all do
        group.add_developer(user)
      end

      it_behaves_like 'read only access to compliance framework'
    end
  end

  context 'when the feature is not licensed' do
    before do
      stub_licensed_features(
        custom_compliance_frameworks: false,
        evaluate_group_level_compliance_pipeline: false,
        group_level_compliance_adherence_report: false
      )
    end

    it_behaves_like 'no access to compliance framework administration'
  end
end
