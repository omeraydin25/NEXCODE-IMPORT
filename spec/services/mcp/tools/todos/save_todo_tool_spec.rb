# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Todos::SaveTodoTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:issue) { create(:issue, project: project) }

  let(:todo) { create(:todo, :mentioned, user: user, project: project, target: issue) }
  let(:params) { { todo_id: todo.id, action: 'mark_done' } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  describe '#build_variables' do
    it 'passes the global ID of the to-do item' do
      expect(tool.build_variables).to eq(input: { id: todo.to_global_id.to_s })
    end
  end

  describe '#execute' do
    let(:unauthorized_error) do
      a_hash_including(
        isError: true,
        content: [a_hash_including(text: ::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)],
        reason: :unauthorized
      )
    end

    it 'marks the to-do item done and returns its numeric id', :aggregate_failures do
      result = tool.execute

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]).to include('id' => todo.id, 'state' => 'done', 'action' => 'mentioned')
      expect(todo.reload).to be_done
    end

    context 'when the to-do item is already done' do
      let(:todo) { create(:todo, :mentioned, :done, user: user, project: project, target: issue) }

      it 'succeeds and leaves it done', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(todo.reload).to be_done
      end
    end

    context 'when the to-do item belongs to another user' do
      let(:todo) { create(:todo, :mentioned, project: project, target: issue) }

      it 'returns an unauthorized error and leaves it pending', :aggregate_failures do
        expect(tool.execute).to match(unauthorized_error)
        expect(todo.reload).to be_pending
      end
    end

    context 'when the to-do item does not exist' do
      let(:params) { { todo_id: non_existing_record_id, action: 'mark_done' } }

      it 'returns the same unauthorized error' do
        expect(tool.execute).to match(unauthorized_error)
      end
    end
  end
end
