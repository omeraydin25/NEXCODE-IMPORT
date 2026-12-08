# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::MessageText, feature_category: :duo_agent_platform do
  def message(content, message_type = 'agent', tool_info: nil)
    Ai::DuoWorkflows::WorkflowCheckpointEventPresenter::DuoMessage.new(
      content: content, message_type: message_type, tool_info: tool_info
    )
  end

  def matching(messages, term)
    matcher = described_class.matcher(term)

    messages.select { |message| described_class.matches?(message, matcher) }
  end

  describe '.matcher' do
    it 'returns nil for a blank term' do
      expect(described_class.matcher(nil)).to be_nil
      expect(described_class.matcher('')).to be_nil
      expect(described_class.matcher('   ')).to be_nil
    end

    it 'builds a case-insensitive matcher for the trimmed term' do
      matcher = described_class.matcher('  Failing ')

      expect(matcher).to match('the FAILING spec')
      expect(matcher).not_to match('the spec')
    end

    it 'treats regexp metacharacters as literal text' do
      matcher = described_class.matcher('user.rb (draft)')

      expect(matcher).to match('app/user.rb (draft)')
      expect(matcher).not_to match('app/userXrb (draft)')
    end
  end

  describe '.matches?' do
    let(:prompt) { message('Fix the failing spec', 'user') }
    let(:response) { message('Reading the Model first.') }
    let(:tool_call) do
      message('', 'tool', tool_info: { 'name' => 'read_file', 'args' => { 'path' => 'app/models/user.rb' } })
    end

    let(:nested_tool_call) do
      message('', 'tool', tool_info: {
        'name' => 'run_command',
        'args' => { 'command' => %w[bundle exec rspec], 'options' => { 'timeout' => 300, 'dry_run' => false } }
      })
    end

    let(:messages) { [prompt, response, tool_call, nested_tool_call] }

    it 'matches the messages whose content contains the term, ignoring case' do
      expect(matching(messages, 'FAILING')).to eq([prompt])
    end

    it 'matches the tool name and the tool argument values' do
      expect(matching(messages, 'read_file')).to eq([tool_call])
      expect(matching(messages, 'model')).to eq([response, tool_call])
    end

    it 'matches nested and non-string argument values' do
      expect(matching(messages, 'rspec')).to eq([nested_tool_call])
      expect(matching(messages, '300')).to eq([nested_tool_call])
    end

    it 'matches a false argument value' do
      expect(matching(messages, 'false')).to eq([nested_tool_call])
    end

    it 'does not match argument names' do
      expect(matching(messages, 'timeout')).to eq([])
    end

    it 'matches nothing when no message contains the term' do
      expect(matching(messages, 'deploy')).to eq([])
    end

    it 'matches every message when the matcher is nil' do
      expect(matching(messages, nil)).to eq(messages)
    end

    it 'ignores tool info that is not a hash' do
      odd = message('', 'tool', tool_info: 'read_file')

      expect(matching([odd], 'read_file')).to eq([])
    end
  end
end
