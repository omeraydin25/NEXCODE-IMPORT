# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Chat::Responder::Slack, feature_category: :integrations do
  let(:chat_name) { create(:chat_name, chat_id: 'U123') }

  let(:pipeline) do
    pipeline = create(:ci_pipeline)

    pipeline.create_chat_data!(
      response_url: 'http://example.com',
      project_id: pipeline.project_id,
      chat_name_id: chat_name.id
    )

    pipeline
  end

  let(:build) { create(:ci_build, pipeline: pipeline) }
  let(:responder) { described_class.new(build) }

  describe '#send_response' do
    before do
      allow(Gitlab::HTTP).to receive(:post).and_call_original

      stub_request(:post, "http://example.com").to_return(status: 200)
    end

    it 'sends a response back to Slack' do
      expect(Gitlab::HTTP).to receive(:post).with(
        'http://example.com',
        { headers: { Accept: 'application/json' }, body: 'hello'.to_json, max_bytes: an_instance_of(Integer) }
      )

      responder.send_response('hello')
    end

    it 'logs failure to send a response back to Slack' do
      stub_request(:post, "http://example.com").to_return(status: 400)

      expect(Gitlab::HTTP).to receive(:post).with(
        'http://example.com',
        { headers: { Accept: 'application/json' }, body: 'hello'.to_json, max_bytes: an_instance_of(Integer) }
      )

      expect(Gitlab::AppLogger)
        .to receive(:warn)
        .with(hash_including(code: 400, message: 'Posting chat response failed'))
        .and_call_original

      responder.send_response('hello')
    end
  end

  describe '#success' do
    it 'returns the output for a successful build' do
      expect(responder)
        .to receive(:send_response)
        .with(hash_including(text: /<@U123>:.+hello/, response_type: :in_channel))

      responder.success('hello')
    end

    it 'limits the output to a fixed size' do
      expect(responder)
        .to receive(:send_response)
        .with(hash_including(text: /The output is too large/))

      responder.success('a' * 4000)
    end

    it 'does not send a response if the output is empty' do
      expect(responder).not_to receive(:send_response)
      expect(Gitlab::AppLogger)
        .to receive(:info)
        .with(hash_including(message: 'Chat pipeline successful, but output is empty'))
        .and_call_original

      responder.success('')
    end
  end

  describe '#failure' do
    it 'returns the output for a failed build' do
      expect(responder).to receive(:send_response).with(
        hash_including(
          text: /<@U123>:.+Sorry, the build failed!/,
          response_type: :in_channel
        )
      )

      responder.failure
    end
  end

  describe '#scheduled_output' do
    it 'returns the output for a scheduled build' do
      output = responder.scheduled_output

      expect(output).to eq({ text: '' })
    end
  end

  describe 'threaded replies' do
    let_it_be_with_reload(:project) { create(:project) }
    let_it_be(:user) { create(:user, username: 'jdoe') }
    let_it_be(:chat_name) { create(:chat_name, user: user, team_id: 'T0001', chat_id: 'U123') }

    let(:pipeline) { create(:ci_pipeline, project: project) }
    let(:build) { create(:ci_build, pipeline: pipeline, name: 'deploy') }
    let(:build_url) { Gitlab::Routing.url_helpers.project_build_url(project, build) }
    let(:post_message_url) { "#{Slack::API::BASE_URL}/chat.postMessage" }
    let(:update_message_url) { "#{Slack::API::BASE_URL}/chat.update" }
    let(:thread_ts) { nil }
    let(:slack_ok) { true }

    let!(:chat_data) do
      create(:ci_pipeline_chat_data,
        pipeline: pipeline, project_id: project.id, chat_name: chat_name,
        response_url: 'http://example.com', channel_xid: 'C123', thread_ts: thread_ts)
    end

    let!(:slack_integration) do
      create(:slack_integration, :project, project: project, team_id: chat_name.team_id)
    end

    def slack_response(body = {})
      { status: 200, body: { ok: slack_ok }.merge(body).to_json, headers: { 'Content-Type' => 'application/json' } }
    end

    def parent_text(prefix)
      "#{prefix} in `#{project.full_path}` by `@jdoe` · <#{build_url}|job>"
    end

    describe '#scheduled_output' do
      let!(:post_message) do
        stub_request(:post, post_message_url)
          .with(body: { channel: 'C123', text: parent_text(':hourglass_flowing_sand: Running `deploy`') }.to_json)
          .to_return(slack_response(channel: 'C123', ts: '1700000000.000100'))
      end

      it 'posts the thread parent, stores its reference and hides the command echo', :aggregate_failures do
        expect(responder.scheduled_output)
          .to eq({ response_type: :ephemeral, text: 'Running `deploy`. The output appears in the thread.' })
        expect(post_message).to have_been_requested
        expect(chat_data.reload).to have_attributes(channel_xid: 'C123', thread_ts: '1700000000.000100')
      end

      context 'when the command has arguments' do
        let!(:post_message) do
          stub_request(:post, post_message_url)
            .with(body: {
              channel: 'C123', text: parent_text(':hourglass_flowing_sand: Running `deploy gstg @U999 x`')
            }.to_json)
            .to_return(slack_response(channel: 'C123', ts: '1700000000.000100'))
        end

        before do
          chat_data.update!(chat_input: 'gstg <@U999> `x`')
        end

        it 'shows the arguments without markup' do
          responder.scheduled_output

          expect(post_message).to have_been_requested
        end
      end

      context 'when the arguments span several lines' do
        let!(:post_message) do
          stub_request(:post, post_message_url)
            .with(body: {
              channel: 'C123', text: parent_text(':hourglass_flowing_sand: Running `deploy gstg prod`')
            }.to_json)
            .to_return(slack_response(channel: 'C123', ts: '1700000000.000100'))
        end

        before do
          chat_data.update!(chat_input: "gstg\nprod")
        end

        it 'keeps the command on one line' do
          responder.scheduled_output

          expect(post_message).to have_been_requested
        end
      end

      context 'when the arguments are too long' do
        let!(:post_message) do
          stub_request(:post, post_message_url)
            .with(body: hash_including(text: /Running `deploy pro\.\.\.` in/))
            .to_return(slack_response(channel: 'C123', ts: '1700000000.000100'))
        end

        before do
          stub_const("#{described_class}::COMMAND_TEXT_LIMIT", 13)
          chat_data.update!(chat_input: 'production now')
        end

        it 'truncates the command' do
          responder.scheduled_output

          expect(post_message).to have_been_requested
        end
      end

      context 'when the job name contains Slack markup' do
        let(:build) { create(:ci_build, pipeline: pipeline, name: 'a`b<!channel>|x') }

        let!(:post_message) do
          stub_request(:post, post_message_url)
            .with(body: {
              channel: 'C123', text: parent_text(':hourglass_flowing_sand: Running `ab!channelx`')
            }.to_json)
            .to_return(slack_response(channel: 'C123', ts: '1700000000.000100'))
        end

        it 'strips the markup from the status message' do
          responder.scheduled_output

          expect(post_message).to have_been_requested
        end
      end

      context 'when Slack rejects the message' do
        let(:slack_ok) { false }

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(chat_data.reload.thread_ts).to be_nil
        end
      end

      context 'when the Slack request raises an HTTP error' do
        before do
          stub_request(:post, post_message_url).to_raise(Net::ReadTimeout)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(chat_data.reload.thread_ts).to be_nil
        end
      end

      context 'when the thread reference cannot be saved' do
        before do
          allow(responder.pipeline.chat_data).to receive(:update).and_return(false)
        end

        it 'logs the failure', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn)
            .with(hash_including(message: 'Saving ChatOps Slack thread failed'))

          expect(responder.scheduled_output).to eq({ text: '' })
        end
      end

      context 'when the integration is inactive' do
        before do
          slack_integration.integration.update!(active: false)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end

      context 'when the active integration has no installation' do
        before do
          integration = slack_integration.integration
          slack_integration.destroy!
          integration.update!(active: true)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end

      context 'when the installation has no bot token' do
        before do
          slack_integration.update!(bot_access_token: nil)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end

      context 'when the installation belongs to another workspace' do
        before do
          slack_integration.update!(team_id: 'T9999')
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end

      context 'when the channel is unknown' do
        before do
          chat_data.update!(channel_xid: nil)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end

      context 'when chatops_slack_threaded_replies is disabled' do
        before do
          stub_feature_flags(chatops_slack_threaded_replies: false)
        end

        it 'does not start a thread', :aggregate_failures do
          expect(responder.scheduled_output).to eq({ text: '' })
          expect(post_message).not_to have_been_requested
        end
      end
    end

    context 'when the command has a thread' do
      let(:thread_ts) { '1700000000.000100' }

      let!(:post_reply) do
        stub_request(:post, post_message_url)
          .with(body: hash_including(channel: 'C123', thread_ts: thread_ts))
          .to_return(slack_response)
      end

      def stub_parent_update(prefix)
        stub_request(:post, update_message_url)
          .with(body: { channel: 'C123', ts: thread_ts, text: parent_text(prefix) }.to_json)
          .to_return(slack_response)
      end

      describe '#success' do
        let!(:update_parent) { stub_parent_update(':white_check_mark: `deploy` passed') }

        context 'when the command has arguments' do
          let!(:update_parent) { stub_parent_update(':white_check_mark: `deploy gstg` passed') }

          before do
            chat_data.update!(chat_input: 'gstg')
          end

          it 'keeps the arguments in the status message' do
            responder.success('hello')

            expect(update_parent).to have_been_requested
          end
        end

        it 'marks the parent as passed and replies in the thread', :aggregate_failures do
          expect(responder).not_to receive(:send_response)

          responder.success('hello')

          expect(update_parent).to have_been_requested
          expect(a_request(:post, post_message_url).with(body: hash_including(text: '<@U123>: hello')))
            .to have_been_requested
        end

        context 'when chatops_slack_threaded_replies is disabled after the thread started' do
          before do
            stub_feature_flags(chatops_slack_threaded_replies: false)
          end

          it 'still finishes the run in the thread', :aggregate_failures do
            expect(responder).not_to receive(:send_response)

            responder.success('hello')

            expect(update_parent).to have_been_requested
            expect(post_reply).to have_been_requested
          end
        end

        it 'marks the parent as passed when the output is empty', :aggregate_failures do
          responder.success('')

          expect(update_parent).to have_been_requested
          expect(post_reply).not_to have_been_requested
        end

        context 'when the parent update fails' do
          before do
            stub_request(:post, update_message_url).to_return(slack_response.merge(body: { ok: false }.to_json))
          end

          it 'still replies in the thread' do
            responder.success('hello')

            expect(post_reply).to have_been_requested
          end
        end

        context 'when the thread reply fails' do
          let(:slack_ok) { false }

          it 'falls back to the response URL' do
            expect(responder).to receive(:send_response).with(hash_including(text: '<@U123>: hello'))

            responder.success('hello')
          end
        end

        context 'when the installation was removed' do
          before do
            slack_integration.destroy!
          end

          it 'replies through the response URL', :aggregate_failures do
            expect(responder).to receive(:send_response).with(hash_including(text: '<@U123>: hello'))

            responder.success('hello')

            expect(update_parent).not_to have_been_requested
          end
        end
      end

      describe '#failure' do
        let!(:update_parent) { stub_parent_update(':x: `deploy` failed') }

        it 'marks the parent as failed and replies in the thread', :aggregate_failures do
          expect(responder).not_to receive(:send_response)

          responder.failure

          expect(update_parent).to have_been_requested
          expect(a_request(:post, post_message_url).with(body: hash_including(text: /Sorry, the build failed!/)))
            .to have_been_requested
        end

        context 'when the thread reply fails' do
          let(:slack_ok) { false }

          it 'falls back to the response URL' do
            expect(responder).to receive(:send_response).with(hash_including(text: /Sorry, the build failed!/))

            responder.failure
          end
        end
      end
    end
  end
end
