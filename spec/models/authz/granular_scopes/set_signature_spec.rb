# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::GranularScopes::SetSignature, feature_category: :permissions do
  let_it_be(:group) { create(:group) }
  let_it_be(:other_group) { create(:group) }

  def scope(boundary, permissions)
    build(:granular_scope, boundary: Authz::Boundary.for(boundary), permissions: permissions)
  end

  describe '.for' do
    let(:scopes) do
      [
        scope(other_group, %w[read_group]),
        scope(:user, %w[read_member_role execute_mcp_tool]),
        scope(group, %w[read_group])
      ]
    end

    it 'lists access, namespace and sorted permissions of each scope, ordered by access and namespace' do
      expect(described_class.for(scopes)).to eq([
        ['selected_memberships', group.id, %w[read_group]],
        ['selected_memberships', other_group.id, %w[read_group]],
        ['user', nil, %w[execute_mcp_tool read_member_role]]
      ])
    end

    it 'is equal for the same set in another order, with symbols for permissions' do
      same_set = [
        scope(group, [:read_group]),
        scope(other_group, [:read_group]),
        scope(:user, [:execute_mcp_tool, :read_member_role])
      ]

      expect(described_class.for(same_set)).to eq(described_class.for(scopes))
    end

    it 'differs when a permission, a namespace or an access level differs', :aggregate_failures do
      signature = described_class.for([scope(:instance, %w[read_member_role]), scope(group, %w[read_group])])

      [
        [scope(:instance, %w[create_member_role]), scope(group, %w[read_group])],
        [scope(:instance, %w[read_member_role]), scope(other_group, %w[read_group])],
        [scope(:user, %w[read_member_role]), scope(group, %w[read_group])],
        [scope(:instance, %w[read_member_role])]
      ].each do |other_set|
        expect(described_class.for(other_set)).not_to eq(signature)
      end
    end

    it 'is empty for an empty set' do
      expect(described_class.for([])).to eq([])
    end
  end
end
