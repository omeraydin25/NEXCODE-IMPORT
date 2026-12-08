# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Chat::Command, feature_category: :integrations do
  let(:chat_name) { create(:chat_name) }
  let(:arguments) { 'foo' }

  let(:command) do
    described_class.new(
      project: project,
      chat_name: chat_name,
      name: 'spinach',
      arguments: arguments,
      channel: '123',
      response_url: 'http://example.com'
    )
  end

  describe '#try_create_pipeline' do
    let(:project) { create(:project) }

    it 'returns nil when the command is not valid' do
      expect(command)
        .to receive(:valid?)
        .and_return(false)

      expect(command.try_create_pipeline).to be_nil
    end

    it 'tries to create the pipeline when a command is valid' do
      expect(command)
        .to receive(:valid?)
        .and_return(true)

      expect(command)
        .to receive(:create_pipeline)

      command.try_create_pipeline
    end
  end

  describe '#create_pipeline' do
    let(:project) { create(:project, :test_repo) }
    let(:pipeline) { command.create_pipeline }

    before do
      stub_ci_pipeline_to_return_yaml_file

      project.add_developer(chat_name.user)
    end

    it 'creates the pipeline' do
      expect(pipeline).to be_persisted

      expect(pipeline.chat_data).to be_persisted
    end

    it 'creates the chat data for the pipeline' do
      expect(pipeline.chat_data).to be_an_instance_of(Ci::PipelineChatData)
    end

    it 'stores the chat name ID in the chat data' do
      expect(pipeline.chat_data.chat_name_id).to eq(chat_name.id)
    end

    it 'stores the response URL in the chat data' do
      expect(pipeline.chat_data.response_url).to eq('http://example.com')
    end

    it 'stores the channel ID in the chat data' do
      expect(pipeline.chat_data.channel_xid).to eq('123')
    end

    it 'stores the arguments in the chat data' do
      expect(pipeline.chat_data.chat_input).to eq('foo')
    end

    context 'when the arguments are longer than the chat data limit' do
      let(:arguments) { 'a' * (Ci::PipelineChatData::CHAT_INPUT_LIMIT + 1) }

      it 'stores them truncated to the limit', :aggregate_failures do
        expect(pipeline).to be_persisted
        expect(pipeline.chat_data.chat_input.length).to eq(Ci::PipelineChatData::CHAT_INPUT_LIMIT)
        expect(pipeline.chat_data.chat_input).to end_with('...')
      end
    end

    context 'when the chatops_slack_threaded_replies flag is disabled' do
      before do
        stub_feature_flags(chatops_slack_threaded_replies: false)
      end

      it 'stores no arguments', :aggregate_failures do
        expect(pipeline).to be_persisted
        expect(pipeline.chat_data.chat_input).to be_nil
      end
    end

    context 'when there are no arguments' do
      let(:arguments) { nil }

      it 'stores no arguments', :aggregate_failures do
        expect(pipeline).to be_persisted
        expect(pipeline.chat_data.chat_input).to be_nil
      end
    end

    it 'creates the environment variables for the pipeline' do
      vars = pipeline.variables.each_with_object({}) do |row, hash|
        hash[row.key] = row.value
      end

      expect(vars['CHAT_INPUT']).to eq('foo')
      expect(vars['CHAT_CHANNEL']).to eq('123')
      expect(vars['CHAT_USER_ID']).to eq(chat_name.chat_id)
    end

    it 'builds a pipeline_variables artifact' do
      expect(pipeline.pipeline_artifacts_pipeline_variables).to be_present
    end
  end
end
