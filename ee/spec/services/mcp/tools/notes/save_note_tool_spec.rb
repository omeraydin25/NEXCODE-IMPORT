# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Notes::SaveNoteTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:group_work_item) { create(:work_item, :epic, namespace: group, iid: 123) }

  let(:params) { { group_id: group.id.to_s, work_item_iid: group_work_item.iid, body: 'Test comment' } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before_all do
    group.add_developer(user)
  end

  describe '#build_variables' do
    context 'with a group work item (epic)' do
      let(:params) do
        {
          group_id: group.id.to_s,
          work_item_iid: group_work_item.iid,
          body: 'Test comment on epic'
        }
      end

      it 'rejects resolvable threads on epics' do
        stub_licensed_features(epics: true)
        params[:resolvable] = true

        expect { tool.build_variables }
          .to raise_error(ArgumentError, 'resolvable: true is only supported for merge requests')
      end

      it 'resolves the epic work item' do
        stub_licensed_features(epics: true)

        variables = tool.build_variables

        expect(variables[:input][:noteableId]).to eq(group_work_item.to_global_id.to_s)
      end

      it 'resolves the epic work item from a URL' do
        stub_licensed_features(epics: true)
        params[:url] = "https://gitlab.com/groups/#{group.full_path}/-/epics/#{group_work_item.iid}"

        variables = tool.build_variables

        expect(variables[:input][:noteableId]).to eq(group_work_item.to_global_id.to_s)
      end
    end
  end
end
