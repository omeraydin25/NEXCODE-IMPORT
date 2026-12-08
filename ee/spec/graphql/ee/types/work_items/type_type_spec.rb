# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::WorkItems::TypeType, feature_category: :team_planning do
  include GraphqlHelpers

  it { expect(described_class).to have_graphql_field(:enabled_by_default_for_new_namespaces) }

  describe 'can_user_create_items field' do
    let_it_be(:project) { create(:project, :private) }
    let_it_be(:reporter) { create(:user, reporter_of: project) }
    let_it_be(:non_member) { create(:user) }

    let(:provider) { ::WorkItems::TypesFramework::Provider.new(project) }
    let(:test_case_type) { provider.find_by_base_type(:test_case) }
    let(:issue_type) { provider.find_by_base_type(:issue) }

    def resolve_can_user_create_items(type, user)
      resolve_field(:can_user_create_items, type, current_user: user,
        ctx: { resource_parent: project.project_namespace })
    end

    before do
      stub_licensed_features(quality_management: true)
    end

    it 'returns true for test cases when the user can create test cases' do
      expect(resolve_can_user_create_items(test_case_type, reporter)).to be(true)
    end

    it 'returns false for test cases when the user cannot create test cases' do
      expect(resolve_can_user_create_items(test_case_type, non_member)).to be(false)
    end

    it 'does not check test case permissions for other types' do
      expect(resolve_can_user_create_items(issue_type, non_member)).to be(true)
    end

    context 'when the work_item_test_case_migration feature flag is disabled' do
      before do
        stub_feature_flags(work_item_test_case_migration: false)
      end

      it 'returns false for test cases' do
        expect(resolve_can_user_create_items(test_case_type, reporter)).to be(false)
      end
    end
  end
end
