# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::WorkItems::GetWorkItemTypesService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }

  let(:service) { described_class.new(name: 'get_work_item_types') }

  before do
    service.set_cred(current_user: user)
    stub_licensed_features(configurable_work_item_types: true)
    stub_saas_features(namespace_scoped_work_item_types: true)
  end

  describe '#execute' do
    # The 2 extra queries are per-custom-type namespace authorization lookups
    # via WorkItems::TypesFramework::Custom::TypePolicy, which should drop to 0 once this issue is fixed.
    # TODO: https://gitlab.com/gitlab-org/gitlab/-/work_items/638682
    it_behaves_like 'an MCP tool that avoids N+1 queries', threshold: 2 do
      let_it_be(:types_root_group) { create(:group, :public) }

      let(:arguments) { { group_id: types_root_group.full_path } }

      before_all do
        types_root_group.add_developer(user)
        create(:work_item_custom_type, namespace: types_root_group)
      end

      def create_additional_records
        2.times { create(:work_item_custom_type, namespace: types_root_group) }
      end
    end
  end
end
