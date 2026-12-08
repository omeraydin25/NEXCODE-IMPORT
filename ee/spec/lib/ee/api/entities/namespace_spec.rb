# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::Namespace, feature_category: :groups_and_projects do
  describe 'billable_members_count', feature_category: :seat_cost_management do
    let_it_be(:owner) { create(:user) }
    let_it_be(:parent) { create(:group, owners: owner) }
    let_it_be(:subgroup) { create(:group, parent: parent, owners: owner) }

    context 'when skip_subgroup_billable_members_count is disabled' do
      before do
        stub_feature_flags(skip_subgroup_billable_members_count: false)
      end

      it 'calculates billable members for subgroups' do
        expect(subgroup).to receive(:billable_members_count).and_call_original

        described_class.new(subgroup, current_user: owner).as_json
      end
    end

    it 'does not calculate billable members for subgroups' do
      expect(subgroup).not_to receive(:billable_members_count)

      described_class.new(subgroup, current_user: owner).as_json
    end

    it 'calculates billable members for top-level groups' do
      expect(parent).to receive(:billable_members_count).and_call_original

      described_class.new(parent, current_user: owner).as_json
    end
  end
end
