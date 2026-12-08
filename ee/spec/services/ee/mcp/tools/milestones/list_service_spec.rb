# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Milestones::ListService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, developers: user) }

  let(:service) { described_class.new(name: 'list_milestones') }

  before do
    service.set_cred(current_user: user)
  end

  describe '#execute' do
    # TODO: https://gitlab.com/gitlab-org/gitlab/-/work_items/638819
    it_behaves_like 'an MCP tool that avoids N+1 queries', threshold: 20 do
      let(:arguments) { { group_id: group.full_path, include_descendants: true } }

      before_all do
        create(:milestone, group: group)
      end

      def create_additional_records
        2.times { create(:milestone, project: create(:project, group: group)) }
      end
    end
  end
end
