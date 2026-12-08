# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::MessageKind, feature_category: :duo_agent_platform do
  def message(message_type, message_sub_type: nil, tool_info: nil, status: nil)
    Ai::DuoWorkflows::WorkflowCheckpointEventPresenter::DuoMessage.new(
      message_type: message_type, message_sub_type: message_sub_type, tool_info: tool_info, status: status
    )
  end

  describe '.of' do
    using RSpec::Parameterized::TableSyntax

    where(:message_type, :message_sub_type, :tool_info, :status, :kind) do
      'user'         | nil                  | nil                                      | nil       | 'prompt'
      'agent'        | nil                  | nil                                      | nil       | 'response'
      'agent'        | 'reasoning'          | nil                                      | nil       | 'response'
      'request'      | nil                  | nil                                      | nil       | 'response'
      'request'      | nil                  | { 'name' => 'clarification_question' }   | nil       | 'response'
      'tool'         | nil                  | { 'name' => 'clarification_question' }   | nil       | 'response'
      'tool'         | 'grep'               | { 'name' => 'grep', 'args' => {} }       | nil       | 'tool'
      'tool'         | nil                  | { 'name' => 'read_file' }                | nil       | 'tool'
      'tool'         | nil                  | { 'name' => 'read_file' }                | 'failure' | 'tool'
      'tool'         | nil                  | nil                                      | 'success' | 'prompt'
      'tool'         | nil                  | nil                                      | nil       | 'prompt'
      'tool'         | nil                  | { 'name' => '', 'args' => {} }           | 'success' | 'prompt'
      'tool'         | nil                  | nil                                      | 'failure' | 'tool'
      'tool'         | nil                  | { 'name' => '', 'args' => {} }           | 'failure' | 'tool'
      'tool'         | 'start_flow'         | { 'name' => 'start_flow' }               | nil       | 'step'
      'tool'         | 'delegation'         | { 'name' => 'delegate_task' }            | nil       | 'step'
      'tool'         | 'delegation_returns' | nil                                      | nil       | 'step'
      'tool'         | nil                  | { 'name' => 'delegate_task' }            | nil       | 'step'
      'system'       | nil                  | nil                                      | nil       | 'step'
      'workflow_end' | nil                  | nil                                      | nil       | 'step'
      'assistant'    | nil                  | nil                                      | nil       | 'unknown'
      nil            | nil                  | nil                                      | nil       | 'unknown'
    end

    with_them do
      it 'classifies the message' do
        duo_message = message(message_type, message_sub_type: message_sub_type, tool_info: tool_info, status: status)

        expect(described_class.of(duo_message)).to eq(kind)
      end
    end
  end

  describe '.matches?' do
    let(:prompt) { message('user') }

    it 'is true when the message is of one of the kinds' do
      expect(described_class.matches?(prompt, %w[prompt tool])).to be(true)
      expect(described_class.matches?(prompt, %w[tool])).to be(false)
    end

    it 'is true for every message when kinds is blank' do
      expect(described_class.matches?(prompt, [])).to be(true)
      expect(described_class.matches?(prompt, nil)).to be(true)
    end
  end
end
