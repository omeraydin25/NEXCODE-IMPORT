# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PushAccessLevel'], feature_category: :source_code_management do
  include GraphqlHelpers

  subject { described_class }

  let(:fields) { %i[access_level access_level_description user group deploy_key member_role] }

  it { is_expected.to have_graphql_fields(fields).only }

  describe '#group' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project, freeze: false) { create(:project, maintainers: user) }
    let_it_be(:group) { create(:group) }
    let_it_be(:project_group_link) { create(:project_group_link, project: project, group: group) }

    let(:protected_branch) { create(:protected_branch, default_access_level: false, project: project) }
    let(:group_access_level) do
      create(:protected_branch_push_access_level, protected_branch: protected_branch, group: group)
    end

    let(:role_access_level) { create(:protected_branch_push_access_level, protected_branch: protected_branch) }

    it 'returns the group of a group access level' do
      expect(batch_sync { resolve_field(:group, group_access_level, current_user: user) }).to eq(group)
    end

    it 'returns nil for a role access level' do
      expect(resolve_field(:group, role_access_level, current_user: user)).to be_nil
    end
  end
end
