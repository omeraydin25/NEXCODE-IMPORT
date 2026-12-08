# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::MessageFilter, feature_category: :duo_agent_platform do
  def message(content, message_type, tool_info: nil)
    Ai::DuoWorkflows::WorkflowCheckpointEventPresenter::DuoMessage.new(
      content: content, message_type: message_type, tool_info: tool_info
    )
  end

  describe '.filter' do
    let(:prompt) { message('Fix the failing spec', 'user') }
    let(:response) { message('Reading the spec first.', 'agent') }
    let(:tool_call) do
      message('', 'tool', tool_info: { 'name' => 'run_command', 'args' => { 'command' => 'bundle exec rspec' } })
    end

    let(:answered_request) { message('Run it?', 'request', tool_info: { 'name' => 'run_command' }) }
    let(:pending_request) { message('Deploy?', 'request', tool_info: { 'name' => 'run_command' }) }
    let(:messages) { [prompt, answered_request, tool_call, response, pending_request] }

    it 'returns the messages untouched when neither kinds nor a search term is given' do
      expect(described_class.filter(messages)).to equal(messages)
      expect(described_class.filter(messages, kinds: [], search: ' ')).to equal(messages)
    end

    it 'keeps the messages of the given kinds' do
      expect(described_class.filter(messages, kinds: %w[prompt tool])).to eq([prompt, tool_call])
    end

    it 'keeps the messages whose content or tool arguments contain the search term, ignoring case' do
      expect(described_class.filter(messages, search: 'SPEC')).to eq([prompt, tool_call, response])
      expect(described_class.filter(messages, search: 'rspec')).to eq([tool_call])
    end

    it 'keeps only the messages that satisfy both kinds and search' do
      expect(described_class.filter(messages, kinds: %w[prompt response], search: 'spec')).to eq([prompt, response])
      expect(described_class.filter(messages, kinds: %w[prompt], search: 'reading')).to eq([])
    end

    context 'with include_pending_requests' do
      def filter(**arguments)
        described_class.filter(messages, include_pending_requests: true, **arguments)
      end

      it 'keeps the pending request whatever kinds and search are given' do
        expect(filter(kinds: %w[tool])).to eq([tool_call, pending_request])
        expect(filter(search: 'fix')).to eq([prompt, pending_request])
        expect(filter(kinds: %w[prompt response], search: 'fix')).to eq([prompt, pending_request])
      end

      it 'keeps every request in the pending tail, including a question with no tool info' do
        question = message('Which branch?', 'request')
        waiting = [*messages, question]

        expect(described_class.filter(waiting, kinds: %w[tool], include_pending_requests: true))
          .to eq([tool_call, pending_request, question])
      end

      it 'returns the messages untouched when neither kinds nor a search term is given' do
        expect(filter(kinds: [], search: nil)).to equal(messages)
      end

      it 'filters an answered request even when kinds drops the message that answered it' do
        waiting = [prompt, answered_request, tool_call, pending_request]

        expect(described_class.filter(waiting, kinds: %w[prompt response], search: 'fix',
          include_pending_requests: true)).to eq([prompt, pending_request])
      end

      it 'filters an answered request like any other message' do
        answered = [prompt, answered_request, tool_call, response]

        expect(described_class.filter(answered, search: 'fix', include_pending_requests: true)).to eq([prompt])
        expect(described_class.filter(answered, search: 'run', include_pending_requests: true))
          .to eq([answered_request, tool_call])
      end
    end

    it 'filters the pending request without the opt-in' do
      expect(described_class.filter(messages, search: 'fix')).to eq([prompt])
      expect(described_class.filter(messages, kinds: %w[prompt], search: 'fix')).to eq([prompt])
    end
  end
end
