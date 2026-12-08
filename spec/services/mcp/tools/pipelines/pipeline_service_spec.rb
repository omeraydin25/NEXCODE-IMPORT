# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Pipelines::PipelineService, feature_category: :mcp_server do
  let(:update_tool) do
    instance_double(Mcp::Tools::Base::ApiTool, name: :update_pipeline, settings: { resource_name: 'pipeline' })
  end

  let(:tools) { [update_tool] }
  let(:service) { described_class.new(tools: tools) }

  describe '.tool_name' do
    it 'returns the correct tool name' do
      expect(described_class.tool_name).to eq('manage_pipeline')
    end
  end

  describe '#unlisted?' do
    it 'is unlisted while it awaits removal' do
      expect(service.unlisted?).to be(true)
    end
  end

  describe '#description' do
    it 'returns the correct description' do
      description = service.description

      expect(description).to include('Update')
      expect(description).to include('use the delete_pipeline tool instead')
    end
  end

  describe '#annotations' do
    it 'returns correct annotations' do
      expect(service.annotations).to eq({
        title: 'Manage pipeline',
        readOnlyHint: false,
        destructiveHint: true,
        idempotentHint: false,
        openWorldHint: true
      })
    end
  end

  describe '#input_schema' do
    it 'matches the expected contract' do
      expect(service.input_schema).to eq(
        {
          type: 'object',
          properties: {
            id: {
              type: 'string',
              description: 'ID or full path of the project'
            },
            pipeline_id: {
              type: 'integer',
              description: 'ID of the pipeline to update.'
            },
            name: {
              type: 'string',
              description: 'New name for the pipeline (for update operation)'
            }
          },
          required: %w[id pipeline_id],
          additionalProperties: false
        }
      )
    end
  end

  describe '#execute' do
    let(:request) { nil }
    let(:params) { { arguments: arguments } }
    let(:mock_response) do
      {
        content: [{ type: 'text', text: '{"id":1,"status":"created"}' }],
        structuredContent: { id: 1, status: 'created' },
        isError: false
      }
    end

    context 'with update pipeline arguments' do
      let(:arguments) { { id: 'project-1', pipeline_id: 123, name: 'New Pipeline Name' } }

      it 'selects the update_pipeline tool' do
        expect(update_tool).to receive(:execute)
          .with(request: request, params: params, reject_unknown_arguments: false).and_return(mock_response)

        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:_meta]).to eq({
          operation: 'update',
          tool: 'update_pipeline',
          aggregator: 'manage_pipeline'
        })
        expect(result[:content].first[:text]).to include('Pipeline updated successfully via manage_pipeline')
        expect(result[:dispatch]).to eq(tool_name: 'update_pipeline')
      end
    end

    context 'when tool is not found' do
      let(:arguments) { { id: 'project-1', pipeline_id: 123, name: 'New Pipeline Name' } }
      let(:service_with_empty_tools) { described_class.new(tools: []) }

      it 'returns error response' do
        result = service_with_empty_tools.execute(request: request, params: params)

        expect(result[:isError]).to be true

        expected_text = "Tool execution failed: manage_pipeline is not available on this GitLab " \
          "instance due to a server configuration problem."
        expect(result[:content].first[:text]).to eq(expected_text)
      end
    end

    context 'when validation fails' do
      let(:arguments) { { id: 'project-1' } }

      it 'returns validation error response' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('Validation error:')
      end
    end

    context 'when tool execution fails' do
      let(:arguments) { { id: 'project-1', pipeline_id: 123, name: 'New Pipeline Name' } }

      before do
        allow(update_tool).to receive(:execute).and_raise(StandardError, 'Pipeline update failed')
      end

      it 'returns execution error response' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to eq('Tool execution failed: Pipeline update failed')
      end
    end

    context 'with pipeline_id alone' do
      let(:arguments) { { id: 'project-1', pipeline_id: 99 } }

      it 'refuses the implicit delete and points to delete_pipeline' do
        expect(update_tool).not_to receive(:execute)

        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to eq(
          'Validation error: To delete a pipeline, use the delete_pipeline tool. ' \
            'manage_pipeline no longer performs implicit deletes.'
        )
      end
    end
  end

  describe '#detect_operation' do
    it 'detects an update' do
      expect(service.send(:detect_operation, { pipeline_id: 123, name: 'New Name' })).to eq(:update)
    end

    context 'with invalid arguments' do
      it 'raises ArgumentError when no operation can be determined' do
        expect { service.send(:detect_operation, { id: 'project-1' }) }.to raise_error(
          ArgumentError,
          /Cannot determine operation/
        )
      end
    end
  end

  describe '#select_tool' do
    it 'selects update_pipeline for an update' do
      expect(service.send(:select_tool, { operation: :update }).name).to eq(:update_pipeline)
    end
  end

  describe '#enhance_response_with_operation' do
    let(:response) do
      {
        content: [{ type: 'text', text: '{"id":1,"status":"updated"}' }],
        structuredContent: { id: 1, status: 'updated' },
        isError: false
      }
    end

    it 'adds operation action to content text for update operation' do
      result = service.send(
        :enhance_response_with_operation,
        response,
        operation: :update,
        tool_name: :update_pipeline,
        action_description: 'Pipeline updated successfully via manage_pipeline.'
      )

      expect(result[:content].first[:text]).to include('Pipeline updated successfully via manage_pipeline')
    end
  end
end
