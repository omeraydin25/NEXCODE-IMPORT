# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Todos::SaveTodoService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:issue) { create(:issue, project: project) }

  let(:todo) { create(:todo, :assigned, user: user, project: project, target: issue) }
  let(:service) { described_class.new(name: 'save_todo') }
  let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }

  before do
    service.set_cred(current_user: user)
  end

  describe 'class configuration' do
    it 'belongs to the core toolset' do
      expect(described_class.version_metadata('0.1.0')[:toolset]).to eq(:core)
    end

    it 'locks the description' do
      expect(described_class.version_metadata('0.1.0')[:description]).to eq(
        'Mark one of your to-do items as done. Pass the numeric todo_id from list_todos ' \
          'and action mark_done. Returns the to-do item with its id, the action that created it, its state, ' \
          'and target URL.'
      )
    end
  end

  describe 'input schema' do
    it 'locks the full input schema for version 0.1.0' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq({
        type: 'object',
        required: %w[todo_id action],
        properties: {
          todo_id: {
            type: 'integer',
            description: 'Numeric ID of the to-do item, from list_todos.'
          },
          action: {
            type: 'string',
            enum: %w[mark_done],
            description: 'Action to perform on the to-do item.'
          }
        }
      })
    end

    it 'rejects an unknown action' do
      result = service.execute(request: request, params: { arguments: { todo_id: todo.id, action: 'restore' } })

      expect(result[:content].first[:text]).to include('Validation error')
    end

    it 'requires action' do
      result = service.execute(request: request, params: { arguments: { todo_id: todo.id } })

      expect(result[:content].first[:text]).to include('Validation error')
    end
  end

  describe '#execute' do
    it 'marks the to-do item done', :aggregate_failures do
      result = service.execute(request: request, params: { arguments: { todo_id: todo.id, action: 'mark_done' } })

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]).to include('id' => todo.id, 'state' => 'done')
      expect(todo.reload).to be_done
    end
  end

  describe '#governed_containers' do
    it 'governs a todo_id by the project of the to-do item' do
      arguments = { todo_id: todo.id, action: 'mark_done' }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to eq([project])
    end

    it 'governs a todo_id by the group of a group-level to-do item' do
      group = create(:group)
      epic_todo = create(:todo, :mentioned, user: user, project: nil, group: group,
        target: create(:work_item, :epic, namespace: group))
      arguments = { todo_id: epic_todo.id, action: 'mark_done' }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to eq([group])
    end

    it 'names the to-do item even when it resolves to nothing', :aggregate_failures do
      arguments = { todo_id: non_existing_record_id, action: 'mark_done' }.with_indifferent_access
      resolved = service.governed_containers(arguments)

      expect(resolved.named).to eq(1)
      expect(resolved.containers).to be_empty
    end
  end
end
