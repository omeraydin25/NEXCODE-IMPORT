# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::DuoWorkflows::WorkflowsInternal, :aggregate_failures, feature_category: :runner_execution do
  include HttpBasicAuthHelpers
  include_context 'workhorse headers'

  let_it_be(:ai_settings, freeze: false) { create(:namespace_ai_settings, duo_workflow_mcp_enabled: true) }
  let_it_be(:group, freeze: false) { create(:group, ai_settings: ai_settings) }
  let_it_be(:project) { create(:project, :small_repo, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let_it_be(:duo_workflow_service_url) { 'duo-workflow-service.example.com:50052' }
  let_it_be(:ai_workflows_oauth_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }

  let_it_be(:ai_catalog_item_version) { create(:ai_catalog_item_version) }

  # A session's own run: Rails mints its token for the workflow's service account,
  # acting for the user through composite identity.
  let_it_be(:flow_service_account) do
    create(:user, :service_account, developer_of: project, composite_identity_enforced: true)
  end

  let_it_be(:flow_oauth_token) do
    create(:oauth_access_token, user: flow_service_account, scopes: ['ai_workflows', 'mcp', "user:#{user.id}"])
  end

  let(:workflow) do
    create(
      :duo_workflows_workflow,
      user: user,
      workflow_definition: workflow_definition,
      pre_approved_agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
      agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
      ai_catalog_item_version_id: ai_catalog_item_version.id,
      summary: "This session succeeded",
      title: "My session title",
      incremental_checkpoints_enabled: true,
      **container_params
    )
  end

  let(:workflow_definition) { 'software_development' }
  let(:container_params) { { project: project } }

  def keep_only_metadata!(workflow)
    workflow.update_columns(
      workflow_definition: ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE,
      service_account_id: flow_service_account.id
    )
  end

  # Examples that include this context share one `workflow` record. Uses
  # `let_it_be_with_reload` because some callers reload `workflow` after changing it.
  shared_context 'with a workflow shared across examples' do
    let_it_be(:workflow_definition) { 'software_development' }
    let_it_be(:container_params) { { project: project } }

    let_it_be_with_reload(:workflow) do
      create(
        :duo_workflows_workflow,
        user: user,
        workflow_definition: workflow_definition,
        pre_approved_agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
        agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
        ai_catalog_item_version_id: ai_catalog_item_version.id,
        summary: "This session succeeded",
        title: "My session title",
        incremental_checkpoints_enabled: true,
        **container_params
      )
    end
  end

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end
  end

  describe 'POST /ai/duo_workflows/workflows/:id/checkpoints' do
    let(:current_time) { Time.current }
    let(:thread_ts) { Gitlab::Utils.uuid_v7 }
    let(:later_thread_ts) { Gitlab::Utils.uuid_v7 }
    let(:parent_ts) { Gitlab::Utils.uuid_v7 }
    let(:checkpoint) { { key: 'value' } }
    let(:metadata) { { key: 'value' } }
    let(:params) { { thread_ts: thread_ts, checkpoint: checkpoint, parent_ts: parent_ts, metadata: metadata } }
    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints" }

    def last_header
      workflow.checkpoint_headers.order(:id).last
    end

    it 'allows creating multiple checkpoints for a workflow without writing the legacy row' do
      expect do
        post api(path, user), params: params, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:created)

        post api(path, user), params: params.merge(thread_ts: later_thread_ts, parent_ts: thread_ts),
          headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:created)
      end.to change { workflow.reload.checkpoint_headers.count }.by(2)
        .and not_change { Ai::DuoWorkflows::Checkpoint.count }

      expect(workflow.checkpoint_headers.distinct.pluck(:project_id)).to eq([project.id])
      # The legacy row is never saved, so there is no id to return.
      expect(json_response).to eq({
        'id' => nil,
        'parent_ts' => thread_ts,
        'thread_ts' => later_thread_ts,
        'checkpoint_ns' => nil
      })
    end

    context 'with checkpoint_ns' do
      let(:params) do
        {
          thread_ts: thread_ts, checkpoint: checkpoint, parent_ts: parent_ts, metadata: metadata,
          checkpoint_ns: 'delegation:task-1'
        }
      end

      it 'persists the checkpoint_ns, scoping the checkpoint to that nested subgraph invocation' do
        post api(path, user), params: params, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:created)

        expect(last_header.checkpoint_ns).to eq('delegation:task-1')
        expect(json_response['checkpoint_ns']).to eq('delegation:task-1')
      end
    end

    context 'with a deeply nested checkpoint_ns' do
      # LangGraph composes checkpoint_ns as one `<node_name>:<task_uuid>` segment per
      # nested subgraph level, joined by `|`, so it grows by ~50 characters per level of
      # subagent nesting. Values well beyond the original 255-character limit must be
      # accepted, otherwise nesting is capped at ~4 levels.
      let(:deep_checkpoint_ns) { Array.new(20) { "research_agent:#{SecureRandom.uuid}" }.join('|') }

      let(:params) do
        {
          thread_ts: thread_ts, checkpoint: checkpoint, parent_ts: parent_ts, metadata: metadata,
          checkpoint_ns: deep_checkpoint_ns
        }
      end

      it 'persists the full checkpoint_ns' do
        expect(deep_checkpoint_ns.length).to be_between(256, 4096)

        post api(path, user), params: params, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:created)

        expect(last_header.checkpoint_ns).to eq(deep_checkpoint_ns)
      end
    end

    context 'without checkpoint_ns' do
      it 'persists a blank checkpoint_ns, representing the top-level flow graph itself' do
        post api(path, user), params: params, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:created)

        expect(last_header.checkpoint_ns).to be_nil
      end
    end

    describe 'setting goal when first checkpoint' do
      let(:checkpoint) do
        {
          "channel_values" => {
            "__start__" => {
              "goal" => "Hello, World!"
            }
          }
        }
      end

      context 'when first checkpoint' do
        it 'updates the workflows goal to be new goal' do
          expect do
            post api(path, user), params: params, headers: workhorse_headers
          end.to change { workflow.reload.goal }.to('Hello, World!')
        end
      end

      context 'when not first checkpoint' do
        # An incremental workflow writes a header for every checkpoint, and
        # first_checkpoint? reads the headers table, so a prior checkpoint has a header.
        let!(:existing_header) do
          create(:duo_workflows_checkpoint_header, workflow: workflow)
        end

        it 'does not update the workflows goal' do
          expect do
            post api(path, user), params: params, headers: workhorse_headers
          end.to not_change { workflow.reload.goal }
        end
      end
    end

    context 'with compressed checkpoint' do
      include_context 'with a workflow shared across examples'

      let(:checkpoint_data) { { 'key' => 'value', 'nested' => { 'data' => 'test' } } }
      let(:compressed_checkpoint) { 'eJyrVspOrVSyUipLzClNVdJRykstLklNUbKqVkpJLEkESpQABZRqawENlQ1i' }
      let(:params) do
        {
          thread_ts: thread_ts,
          compressed_checkpoint: compressed_checkpoint,
          parent_ts: parent_ts,
          metadata: metadata
        }
      end

      it 'successfully creates a checkpoint with compressed data' do
        expect do
          post api(path, user), params: params, headers: workhorse_headers
          expect(response).to have_gitlab_http_status(:created)
        end.to change { workflow.reload.checkpoint_headers.count }.by(1)

        expect(last_header.checkpoint).to eq(checkpoint_data)
      end

      context 'with invalid compressed data' do
        let(:compressed_checkpoint) { 'invalid-zlib-base64' }

        it 'fails to create a checkpoint with error' do
          post api(path, user), params: params, headers: workhorse_headers
          expect(response).to have_gitlab_http_status(:bad_request)
          expect(response.body)
            .to eq({ message: "400 Bad request - Invalid compressed checkpoint data: invalid base64" }.to_json)
        end
      end
    end

    context 'with uncompressed checkpoint' do
      it 'successfully creates a checkpoint with uncompressed data' do
        expect do
          post api(path, user), params: params, headers: workhorse_headers
          expect(response).to have_gitlab_http_status(:created)
        end.to change { workflow.reload.checkpoint_headers.count }.by(1)

        expect(last_header.checkpoint).to eq({ 'key' => 'value' })
      end
    end

    context 'with namespace-level chat workflow' do
      let(:workflow_definition) { 'chat' }
      let(:container_params) { { namespace_id: group.id } }

      it 'has correct attributes in checkpoint records' do
        expect(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :agentic_chat).and_return(true)

        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.checkpoint_headers.distinct.pluck(:namespace_id)).to eq([group.id])
      end
    end

    context 'when authenticated with a token that has the ai_workflows scope' do
      include_context 'with a workflow shared across examples'

      it 'is successful' do
        post api(path, oauth_access_token: ai_workflows_oauth_token),
          params: params.merge(thread_ts: later_thread_ts, parent_ts: thread_ts), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
      end

      it "fails when request doesn't have workhorse headers" do
        post api(path, oauth_access_token: ai_workflows_oauth_token),
          params: params.merge(thread_ts: later_thread_ts, parent_ts: thread_ts)

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it "fails when creating a checkpoint for another user's remote execution workflow" do
        other_user = create(:user, maintainer_of: project)
        other_workflow = create(:duo_workflows_workflow, user: other_user, project: project, environment: :web,
          workflow_definition: :convert_to_gitlab_ci)
        checkpoint_path = "/ai/duo_workflows/workflows/#{other_workflow.id}/checkpoints"

        post api(checkpoint_path, oauth_access_token: ai_workflows_oauth_token),
          params: params.merge(thread_ts: later_thread_ts, parent_ts: thread_ts), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    it 'fails if the thread_ts is an empty string' do
      post api(path, user), params: params.merge(thread_ts: ''), headers: workhorse_headers
      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to include("can't be blank")
    end

    context 'with model_metadata_json' do
      include_context 'with a workflow shared across examples'

      let(:model_metadata) { '{"model":"claude-3"}' }

      it 'persists model_metadata_json on the workflow' do
        post api(path, user), params: params.merge(model_metadata_json: model_metadata), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.reload.model_metadata_json).to eq(model_metadata)
      end

      it 'creates checkpoint successfully without model_metadata_json' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.reload.model_metadata_json).to be_nil
      end
    end

    context 'with flow_metadata_json' do
      include_context 'with a workflow shared across examples'

      let(:flow_metadata) { '{"flow_id":"software_development","flow_version":"1.0.0"}' }

      it 'persists flow_metadata_json on the workflow' do
        post api(path, user), params: params.merge(flow_metadata_json: flow_metadata), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.reload.flow_metadata_json).to eq(flow_metadata)
      end

      it 'creates checkpoint successfully without flow_metadata_json' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.reload.flow_metadata_json).to be_nil
      end
    end

    context 'with channel_blobs' do
      let(:channel_blobs) do
        [
          { channel: 'messages', version: '1', write_type: 'msgpack',
            step_action: 'conversation', data: Base64.strict_encode64('blob1') },
          { channel: 'search', version: '2', write_type: 'msgpack',
            step_action: 'compaction', data: Base64.strict_encode64('blob2') }
        ]
      end

      it 'creates the checkpoint and stores the blobs' do
        expect do
          post api(path, user), params: params.merge(channel_blobs: channel_blobs, current_thread: 1),
            headers: workhorse_headers
        end.to change { workflow.reload.checkpoint_headers.count }.by(1)
          .and change { Ai::DuoWorkflows::CheckpointBlob.count }.by(2)

        expect(response).to have_gitlab_http_status(:created)
        blobs = workflow.checkpoint_blobs.order(:id)
        expect(blobs.map(&:channel)).to eq(%w[messages search])
        expect(blobs.map(&:thread_ts).uniq).to eq([thread_ts])
        expect(blobs.map(&:step_action)).to eq(%w[conversation compaction])
        expect(blobs.map(&:current_thread).uniq).to eq([1])
        # The base64 `data` payload is decoded to raw bytes for the bytea column.
        expect(blobs.map(&:data)).to eq(%w[blob1 blob2])
      end
    end

    context 'with a checkpoint carrying channel_values' do
      let(:checkpoint) do
        { 'v' => 1, 'channel_versions' => { 'messages' => '1', 'branch:to:agent' => '2' },
          'channel_values' => { 'messages' => %w[a b], 'branch:to:agent' => nil } }
      end

      it 'records the live channel membership on the header' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(last_header.channel_keys).to match_array(['messages', 'branch:to:agent'])
        expect(last_header.checkpoint).not_to have_key('channel_values')
      end
    end

    context 'when channel_values carries more channels than the header can record' do
      let(:limit) { Ai::DuoWorkflows::CheckpointHeader::CHANNEL_KEYS_LIMIT }
      let(:checkpoint) { { 'v' => 1, 'channel_values' => (0..limit).to_h { |i| ["chan#{i}", "v#{i}"] } } }

      it 'returns a legible 400 rather than leaking the check constraint violation' do
        expect { post api(path, user), params: params, headers: workhorse_headers }
          .to not_change { workflow.reload.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to include("more than the #{limit} a checkpoint header can record")
        expect(json_response['message']).not_to include('CheckViolation')
      end
    end

    context 'with a channel_keys param' do
      include_context 'with a workflow shared across examples'

      let(:checkpoint) do
        { 'v' => 1, 'channel_versions' => { 'messages' => '1' },
          'channel_values' => { 'messages' => %w[a b] } }
      end

      it 'records the param on the header instead of the channel_values keys' do
        post api(path, user), params: params.merge(channel_keys: %w[messages ui_chat_log]),
          headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(last_header.channel_keys).to eq(%w[messages ui_chat_log])
      end

      it 'rejects more than 100 channel_keys' do
        post api(path, user), params: params.merge(channel_keys: Array.new(101) { |i| "c#{i}" }),
          headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('must contain at most 100 items')
      end

      it 'accepts the limits at their boundary' do
        keys = Array.new(99) { |i| "c#{i}" } + ['a' * 255]

        post api(path, user), params: params.merge(channel_keys: keys), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
        expect(last_header.channel_keys).to eq(keys)
      end

      it 'rejects a channel key longer than the blob channel column' do
        post api(path, user), params: params.merge(channel_keys: ['a' * 256]), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('items must be 1 to 255 characters')
      end

      it 'rejects a blank channel key, which no blob can ever match' do
        post api(path, user), params: params.merge(channel_keys: ['']), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('items must be 1 to 255 characters')
      end

      # dry-types coerces a blank scalar to [], which the service would take as an
      # authoritative "no live channels" and the read path would fold to nothing.
      it 'rejects a blank channel_keys value rather than reading it as an empty membership' do
        post api(path, user), params: params.merge(channel_keys: ''), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'rejects a non-array channel_keys value' do
        post api(path, user), params: params.merge(channel_keys: { messages: '1' }), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'with a consumed_message_ids param' do
      include_context 'with a workflow shared across examples'

      def mailbox_message(status = :queued)
        create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: status)
      end

      def save_checkpoint(ids, as: nil)
        post api(path, user), params: params.merge(consumed_message_ids: ids), headers: workhorse_headers, as: as
      end

      it 'consumes a queued message with the checkpoint' do
        message = mailbox_message

        expect { save_checkpoint([message.correlation_id], as: :json) }
          .to change { workflow.checkpoint_headers.count }.by(1)

        expect(response).to have_gitlab_http_status(:created)
        expect(message.reload).to be_consumed
      end

      it 'refuses a checkpoint that names a returned message' do
        message = mailbox_message(:returned)

        expect { save_checkpoint([message.correlation_id]) }.to not_change { workflow.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:conflict)
        expect(json_response['message']).to include('not a queued or consumed mailbox message')
        expect(message.reload).to be_returned
      end

      it 'refuses a checkpoint that names an unknown message' do
        expect { save_checkpoint([SecureRandom.uuid]) }.to not_change { workflow.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:conflict)
      end

      it 'consumes a message that is named with upper-case letters' do
        message = mailbox_message

        expect { save_checkpoint([message.correlation_id.upcase], as: :json) }
          .to change { workflow.checkpoint_headers.count }.by(1)

        expect(response).to have_gitlab_http_status(:created)
        expect(message.reload).to be_consumed
      end

      # Not a conflict: that answer tells the caller that a message was returned.
      it 'answers service unavailable when the database cannot lock the messages in time' do
        message = mailbox_message
        allow(::Ai::DuoWorkflows::Event).to receive(:consume_mailbox_messages)
          .and_raise(ActiveRecord::LockWaitTimeout, 'PG::LockNotAvailable: ERROR: canceling statement')

        expect { save_checkpoint([message.correlation_id]) }.to not_change { workflow.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(json_response['message'])
          .to eq('The checkpoint was not stored because the database was busy. Try again.')
        expect(message.reload).to be_queued
      end

      it 'stores the checkpoint when the list is empty or null' do
        message = mailbox_message

        expect { [[], nil].each { |ids| save_checkpoint(ids, as: :json) } }
          .to change { workflow.checkpoint_headers.count }.by(2)

        expect(message.reload).to be_queued
      end

      it 'rejects an ID that is not a UUID' do
        save_checkpoint(['turn-1'])

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('items must be UUIDs')
      end

      context 'when the value is not a list of strings' do
        let_it_be(:message_id) { SecureRandom.uuid }

        # dry-types coerces a blank scalar to [], which would store the checkpoint as if it named
        # no messages. The limit validator raises on a value with no size, such as `true`.
        where(:ids) do
          [[''], [ref(:message_id)], [true], [1.5], [{ id: ref(:message_id) }], [[nil]], [[[ref(:message_id)]]]]
        end

        with_them do
          it 'rejects the value and stores no checkpoint' do
            expect { save_checkpoint(ids, as: :json) }.to not_change { workflow.checkpoint_headers.count }

            expect(response).to have_gitlab_http_status(:bad_request)
          end
        end
      end

      it 'accepts 100 IDs' do
        messages = Array.new(100) { mailbox_message }

        save_checkpoint(messages.map(&:correlation_id))

        expect(response).to have_gitlab_http_status(:created)
        expect(workflow.events.mailbox_message.consumed.count).to eq(100)
        expect(workflow.events.mailbox_message.queued).to be_empty
      end

      it 'rejects more than 100 IDs' do
        save_checkpoint(Array.new(101) { SecureRandom.uuid })

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('must contain at most 100 items')
      end
    end

    context 'when channel_blobs params exceed their limits' do
      include_context 'with a workflow shared across examples'

      it 'rejects a data value larger than the base64 blob limit before decoding' do
        oversized = 'a' * 1_398_105

        expect do
          post api(path, user),
            params: params.merge(channel_blobs: [{ channel: 'messages', version: '1', write_type: 'msgpack',
                                                   step_action: 'conversation', data: oversized }]),
            headers: workhorse_headers
        end.to not_change { Ai::DuoWorkflows::CheckpointBlob.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('must be less than 1398104 characters')
      end

      it 'rejects more than 100 channel_blobs' do
        blobs = Array.new(101) do |i|
          { channel: "c#{i}", version: i.to_s, write_type: 'msgpack',
            step_action: 'conversation', data: Base64.strict_encode64('x') }
        end

        post api(path, user), params: params.merge(channel_blobs: blobs), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('must contain at most 100 items')
      end

      it 'rejects an invalid step_action' do
        post api(path, user),
          params: params.merge(channel_blobs: [{ channel: 'messages', version: '1', write_type: 'msgpack',
                                                 step_action: 'invalid', data: Base64.strict_encode64('blob') }]),
          headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'with channel_blobs and incremental checkpoints disabled on the workflow' do
      let(:workflow) do
        create(
          :duo_workflows_workflow,
          user: user,
          workflow_definition: workflow_definition,
          pre_approved_agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
          agent_privileges: [Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
          ai_catalog_item_version_id: ai_catalog_item_version.id,
          summary: "This session succeeded",
          title: "My session title",
          incremental_checkpoints_enabled: false,
          **container_params
        )
      end

      let(:channel_blobs) do
        [{ channel: 'messages', version: '1', write_type: 'msgpack',
           step_action: 'conversation', data: Base64.strict_encode64('blob') }]
      end

      it 'ignores channel_blobs and creates the checkpoint only' do
        expect do
          post api(path, user), params: params.merge(channel_blobs: channel_blobs), headers: workhorse_headers
        end.to change { workflow.reload.checkpoints.count }.by(1)
          .and not_change { Ai::DuoWorkflows::CheckpointBlob.count }

        expect(response).to have_gitlab_http_status(:created)
      end
    end

    context 'when the flow is gated by a feature flag', :saas_gitlab_com_subscriptions do
      let(:workflow_definition) { ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE }

      it 'refuses the checkpoint while the flag is off for the root namespace' do
        stub_feature_flags(bl_security_analyzer: false)

        expect do
          post api(path, user), params: params, headers: workhorse_headers
        end.not_to change { workflow.reload.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'refuses the checkpoint while the flag is on only for another namespace' do
        stub_feature_flags(bl_security_analyzer: create(:group))

        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'creates the checkpoint while the flag is on for the root namespace' do
        stub_feature_flags(bl_security_analyzer: group)

        expect do
          post api(path, user), params: params, headers: workhorse_headers
        end.to change { workflow.reload.checkpoint_headers.count }.by(1)

        expect(response).to have_gitlab_http_status(:created)
      end
    end

    context 'when the workflow definition is not a flagged flow' do
      it 'creates the checkpoint while an unrelated flow flag is off' do
        stub_feature_flags(bl_security_analyzer: false)

        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:created)
      end
    end

    context 'when a flow without a feature flag is available on this deployment' do
      let(:workflow_definition) { 'code_review/v1' }

      it 'creates the checkpoint' do
        expect do
          post api(path, user), params: params, headers: workhorse_headers
        end.to change { workflow.reload.checkpoint_headers.count }.by(1)

        expect(response).to have_gitlab_http_status(:created)
      end
    end

    context 'when a flow without a feature flag is not available on this deployment', :saas_gitlab_com_subscriptions do
      let(:workflow_definition) { ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE }

      before do
        allow(::Ai::Catalog::FoundationalFlow.bl_security_experimental)
          .to receive_messages(feature_flag: nil, available_on: %i[self_managed])
      end

      it 'refuses the checkpoint' do
        expect do
          post api(path, user), params: params, headers: workhorse_headers
        end.not_to change { workflow.reload.checkpoint_headers.count }

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('403 Forbidden - This flow is not available')
      end
    end
  end

  describe 'GET /ai/duo_workflows/workflows/:id/checkpoints' do
    include_context 'with a workflow shared across examples'

    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints" }

    # These specs assert the legacy checkpoints table, which the factory writes
    # without the header an incremental workflow always gets, so keep the workflow
    # on the legacy read path.
    before do
      workflow.update!(incremental_checkpoints_enabled: false)
    end

    it 'returns the checkpoints in descending order of thread_ts' do
      checkpoint1 = create(:duo_workflows_checkpoint, workflow: workflow)
      checkpoint2 = create(:duo_workflows_checkpoint, workflow: workflow)
      workflow.checkpoints << checkpoint1
      workflow.checkpoints << checkpoint2

      get api(path, user), headers: workhorse_headers
      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.pluck('id')).to eq([checkpoint2.id.first, checkpoint1.id.first])
      expect(json_response.pluck('thread_ts')).to eq([checkpoint2.thread_ts, checkpoint1.thread_ts])
      expect(json_response.pluck('parent_ts')).to eq([checkpoint2.parent_ts, checkpoint1.parent_ts])
      expect(json_response[0]).to have_key('checkpoint')
      expect(json_response[0]).not_to have_key('compressed_checkpoint')
      expect(json_response[0]).to have_key('metadata')
    end

    it "fails when request doesn't have workhorse headers" do
      get api(path, user)

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    context 'with checkpoint_ns parameter' do
      let_it_be(:top_level_checkpoint) { create(:duo_workflows_checkpoint, workflow: workflow) }
      let_it_be(:nested_checkpoint) do
        create(:duo_workflows_checkpoint, workflow: workflow, checkpoint_ns: 'delegation:task-1')
      end

      it 'returns only checkpoints in the given namespace' do
        get api(path, user), params: { checkpoint_ns: 'delegation:task-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to eq([nested_checkpoint.id.first])
      end

      it 'returns only top-level checkpoints for a blank checkpoint_ns' do
        get api(path, user), params: { checkpoint_ns: '' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to eq([top_level_checkpoint.id.first])
      end

      it 'returns checkpoints from every namespace when checkpoint_ns is omitted, unfiltered' do
        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to contain_exactly(top_level_checkpoint.id.first, nested_checkpoint.id.first)
      end
    end

    context 'with accept_compressed parameter' do
      let_it_be(:checkpoint, freeze: false) { create(:duo_workflows_checkpoint, workflow: workflow) }

      before_all { workflow.checkpoints << checkpoint }

      it 'returns compressed checkpoints when accept_compressed is true' do
        get api(path, user), params: { accept_compressed: true }, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:ok)

        compressed_data = json_response[0]['compressed_checkpoint']
        expect(compressed_data).to eq('eJyrVspOrVSyUipLzClNVaoFAChMBSE=')
        decompressed = ::Gitlab::Json::SafeParser.parse(Zlib::Inflate.inflate(Base64.strict_decode64(compressed_data)))
        expect(decompressed).to eq(checkpoint.checkpoint)
        expect(json_response[0]).not_to have_key('checkpoint')
      end

      it 'returns uncompressed checkpoints when accept_compressed is false' do
        get api(path, user), params: { accept_compressed: false }, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response[0]['checkpoint']).to eq(checkpoint.checkpoint)
        expect(json_response[0]).not_to have_key('compressed_checkpoint')
      end

      it 'returns uncompressed checkpoints by default' do
        get api(path, user), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response[0]['checkpoint']).to eq(checkpoint.checkpoint)
      end
    end

    context 'when the flow keeps only metadata' do
      before do
        keep_only_metadata!(workflow)
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow,
          checkpoint: { 'v' => 1, 'channel_values' => {
            'status' => 'Completed',
            'conversation_history' => { 'agent' => [{ 'content' => 'prompt' }] },
            'ui_chat_log' => [{ 'content' => 'model output', 'message_type' => 'agent' }]
          } },
          metadata: { 'step' => 1, 'source' => 'loop', 'writes' => { 'agent' => 'model output' } })
        create(:duo_workflows_checkpoint_write, workflow: workflow, thread_ts: checkpoint.thread_ts,
          data: 'interrupt prompt')
      end

      it 'serves status and a content-free chat log, compressed or not' do
        [false, true].each do |accept_compressed|
          get api(path, user), params: { accept_compressed: accept_compressed }, headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          served = json_response[0]['checkpoint'] || ::Gitlab::Json::SafeParser.parse(
            Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
          )
          expect(served['channel_values'].keys).to contain_exactly('status', 'ui_chat_log')
          expect(served['channel_values']['ui_chat_log']).to contain_exactly(
            a_hash_including('message_type' => 'agent', 'content' => '')
          )
          expect(json_response[0]['metadata']).to eq('step' => 1, 'source' => 'loop')
          expect(json_response[0]['checkpoint_writes']).to eq([])
        end
      end

      it 'serves the session its complete checkpoint, which it resumes from' do
        get api(path, oauth_access_token: flow_oauth_token), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response[0]['checkpoint']['channel_values']).to include(
          'conversation_history' => { 'agent' => [{ 'content' => 'prompt' }] },
          'ui_chat_log' => [{ 'content' => 'model output', 'message_type' => 'agent' }]
        )
        expect(json_response[0]['metadata']).to include('writes' => { 'agent' => 'model output' })
        expect(json_response[0]['checkpoint_writes']).to contain_exactly(a_hash_including('data' => 'interrupt prompt'))
      end

      context 'when the caller is not the session' do
        let_it_be(:other_service_account) do
          create(:user, :service_account, developer_of: project, composite_identity_enforced: true)
        end

        def expect_status_and_content_free_chat_log
          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response[0]['checkpoint']['channel_values'].keys).to contain_exactly('status', 'ui_chat_log')
          expect(json_response[0]['checkpoint']['channel_values']['ui_chat_log']).to contain_exactly(
            a_hash_including('content' => '')
          )
          expect(json_response[0]['checkpoint_writes']).to eq([])
        end

        it 'serves the owner personal access token no content' do
          token = create(:personal_access_token, user: user, scopes: [:api])

          get api(path, personal_access_token: token), headers: workhorse_headers

          expect_status_and_content_free_chat_log
        end

        it 'serves the owner ai_workflows token, as direct_access mints it, no content' do
          token = create(:oauth_access_token, user: user, scopes: %w[ai_workflows mcp])

          get api(path, oauth_access_token: token), headers: workhorse_headers

          expect_status_and_content_free_chat_log
        end

        it 'serves a session without a service account no content' do
          workflow.update_column(:service_account_id, nil)

          get api(path, oauth_access_token: flow_oauth_token), headers: workhorse_headers

          expect_status_and_content_free_chat_log
        end

        it 'serves another service account acting for the owner no content' do
          token = create(:oauth_access_token, user: other_service_account,
            scopes: ['ai_workflows', 'mcp', "user:#{user.id}"])

          get api(path, oauth_access_token: token), headers: workhorse_headers

          expect_status_and_content_free_chat_log
        end
      end
    end

    context 'with channels parameter' do
      let_it_be(:checkpoint) do
        create(:duo_workflows_checkpoint, workflow: workflow, checkpoint: {
          'v' => 1,
          'channel_values' => { 'status' => 'Running', 'ui_chat_log' => [{ 'content' => 'hi' }], 'goal' => 'ship' }
        })
      end

      it 'returns only the requested channels' do
        get api(path, user), params: { channels: 'status' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response[0]['checkpoint']).to eq('v' => 1, 'channel_values' => { 'status' => 'Running' })
      end

      it 'accepts the array form' do
        get api(path, user), params: { channels: %w[status ui_chat_log] }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response[0]['checkpoint']['channel_values'].keys).to contain_exactly('status', 'ui_chat_log')
      end

      it 'compresses the filtered checkpoint when accept_compressed is true' do
        get api(path, user), params: { channels: %w[status], accept_compressed: true }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        decompressed = ::Gitlab::Json::SafeParser.parse(
          Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
        )
        expect(decompressed['channel_values']).to eq('status' => 'Running')
      end

      it 'serves a checkpoint that is not a Hash unchanged' do
        malformed = create(:duo_workflows_checkpoint, workflow: workflow, checkpoint: 'not a hash')

        get api(path, user), params: { channels: 'status' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.find { |cp| cp['id'] == malformed.id.first }['checkpoint']).to eq('not a hash')
      end

      it 'rejects an empty channel list' do
        get api(path, user), params: { channels: '' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'rejects more channels than a header can declare' do
        channels = Array.new(::Ai::DuoWorkflows::CheckpointHeader::CHANNEL_KEYS_LIMIT + 1) { |i| "c#{i}" }

        get api(path, user), params: { channels: channels.join(',') }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when the workflow reconstructs checkpoints from blobs' do
      before do
        workflow.update!(incremental_checkpoints_enabled: true)
      end

      def json_blob(channel:, version:, value:, thread_ts:, step_action: 'conversation')
        create(:duo_workflows_checkpoint_blob, workflow: workflow, thread_ts: thread_ts, channel: channel,
          version: version, write_type: 'json', step_action: step_action,
          data: Zlib::Deflate.deflate(::Gitlab::Json.dump(value)))
      end

      it 'serves a metadata-only flow its chat log without text, compressed' do
        keep_only_metadata!(workflow)
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1',
          channel_keys: %w[ui_chat_log handover])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'model output' }], thread_ts: 'ts-1')
        json_blob(channel: 'handover', version: '1', value: [{ 'content' => 'tool output' }], thread_ts: 'ts-1')
        create(:duo_workflows_checkpoint_write, workflow: workflow, thread_ts: 'ts-1', data: 'interrupt prompt')

        get api(path, user), params: { accept_compressed: true }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        served = ::Gitlab::Json::SafeParser.parse(
          Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
        )
        expect(served['channel_values'].keys).to eq(['ui_chat_log'])
        expect(served['channel_values']['ui_chat_log']).to contain_exactly(a_hash_including('content' => ''))
        expect(json_response[0]['checkpoint_writes']).to eq([])
      end

      it 'serves the session a metadata-only flow its complete reconstructed checkpoint' do
        keep_only_metadata!(workflow)
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1',
          channel_keys: %w[ui_chat_log handover])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'model output' }], thread_ts: 'ts-1')
        json_blob(channel: 'handover', version: '1', value: [{ 'content' => 'tool output' }], thread_ts: 'ts-1')

        get api(path, oauth_access_token: flow_oauth_token), params: { accept_compressed: true },
          headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        served = ::Gitlab::Json::SafeParser.parse(
          Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
        )
        expect(served['channel_values']).to eq(
          'ui_chat_log' => [{ 'content' => 'model output' }], 'handover' => [{ 'content' => 'tool output' }]
        )
      end

      it 'serves headers with reconstructed channel_values, newest thread_ts first' do
        header1 = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1')
        header2 = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-2',
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'hi' }], thread_ts: 'ts-2')
        checkpoint_write = create(:duo_workflows_checkpoint_write, thread_ts: header2.thread_ts, workflow: workflow)

        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('thread_ts')).to eq([header2.thread_ts, header1.thread_ts])
        expect(json_response[0]['id']).to eq(header2.id.first)
        expect(json_response[0]['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'hi' }])
        expect(json_response[0]['checkpoint_writes'][0]['id']).to eq(checkpoint_write.id)
      end

      # A header is written for every checkpoint whenever incremental checkpoints are
      # on, so a dual-written checkpoint has both rows. Serve the header: compaction
      # truncates the full row's ui_chat_log, and only the blobs keep the history.
      it 'serves the blob-reconstructed history for a checkpoint that also has a legacy row' do
        create(:duo_workflows_checkpoint, workflow: workflow, thread_ts: 'ts-shared',
          checkpoint: { 'channel_values' => { 'ui_chat_log' => [{ 'content' => 'truncated' }] } })
        header = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-shared',
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', step_action: 'compaction',
          value: [{ 'content' => 'first' }], thread_ts: 'ts-shared')
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'second' }], thread_ts: 'ts-shared')

        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to eq([header.id.first])
        expect(json_response[0]['checkpoint']['channel_values']['ui_chat_log'])
          .to eq([{ 'content' => 'first' }, { 'content' => 'second' }])
      end

      it 'paginates in the database rather than loading every checkpoint' do
        5.times { |i| create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "ts-#{i}") }

        get api(path, user), params: { per_page: 2, page: 1 }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('thread_ts')).to eq(%w[ts-4 ts-3])
        expect(response.headers['X-Total']).to eq('5')
        expect(response.headers['X-Per-Page']).to eq('2')
      end

      it 'applies checkpoint_ns filtering to header-only checkpoints too' do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-top')
        nested_header = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-nested',
          checkpoint_ns: 'delegation:task-1')

        get api(path, user), params: { checkpoint_ns: 'delegation:task-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to eq([nested_header.id.first])
      end

      it 'rebuilds channel_values inside the compressed checkpoint when accept_compressed is true' do
        header = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-compressed',
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'hi' }], thread_ts: header.thread_ts)

        get api(path, user), params: { accept_compressed: true }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        decompressed = ::Gitlab::Json::SafeParser.parse(
          Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
        )
        expect(decompressed['channel_values']['ui_chat_log']).to eq([{ 'content' => 'hi' }])
        expect(json_response[0]).not_to have_key('checkpoint')
      end

      it 'loads the page blobs in a single query rather than one per checkpoint' do
        # A linear chain, so every checkpoint's ancestor chain overlaps the others:
        # the per-checkpoint version issued one blob query each over the same rows.
        parent = nil
        9.times do |i|
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "ts-#{i}", parent_ts: parent,
            channel_keys: %w[ui_chat_log])
          json_blob(channel: 'ui_chat_log', version: (i + 1).to_s, value: [{ 'content' => "m#{i}" }],
            thread_ts: "ts-#{i}")
          parent = "ts-#{i}"
        end

        recorder = ActiveRecord::QueryRecorder.new { get api(path, user), headers: workhorse_headers }

        blob_queries = recorder.log.count { |query| query.include?('p_duo_workflows_checkpoint_blobs') }
        expect(blob_queries).to eq(1)
      end

      context 'with channels parameter' do
        before do
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1',
            checkpoint: { 'v' => 1 }, channel_keys: %w[status ui_chat_log])
          json_blob(channel: 'status', version: '1', step_action: 'compaction', value: 'Running', thread_ts: 'ts-1')
          json_blob(channel: 'ui_chat_log', version: '1', step_action: 'compaction',
            value: [{ 'content' => 'hi' }], thread_ts: 'ts-1')
        end

        it 'reconstructs only the requested channels' do
          get api(path, user), params: { channels: 'status' }, headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response[0]['checkpoint']).to eq('v' => 1, 'channel_values' => { 'status' => 'Running' })
        end

        it 'compresses the filtered checkpoint for the array form with accept_compressed' do
          get api(path, user), params: { channels: %w[status], accept_compressed: true }, headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          decompressed = ::Gitlab::Json::SafeParser.parse(
            Zlib::Inflate.inflate(Base64.strict_decode64(json_response[0]['compressed_checkpoint']))
          )
          expect(decompressed['channel_values']).to eq('status' => 'Running')
        end

        it "loads no other channel's blobs" do
          recorder = ActiveRecord::QueryRecorder.new do
            get api(path, user), params: { channels: 'status' }, headers: workhorse_headers
          end

          blob_queries = recorder.log.select { |query| query.include?('p_duo_workflows_checkpoint_blobs') }
          expect(blob_queries.size).to eq(1)
          expect(blob_queries.first).to include(%q("channel" = 'status'))
        end

        it "loads no other channel's blobs when a group lacks its compaction anchor" do
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-2', parent_ts: 'ts-1',
            current_thread: 1, checkpoint: { 'v' => 1 }, channel_keys: %w[status ui_chat_log])
          json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'more' }], thread_ts: 'ts-2')

          recorder = ActiveRecord::QueryRecorder.new do
            get api(path, user), params: { channels: 'status' }, headers: workhorse_headers
          end

          expect(response).to have_gitlab_http_status(:ok)
          blob_queries = recorder.log.select { |query| query.include?('p_duo_workflows_checkpoint_blobs') }
          expect(blob_queries.size).to eq(2)
          expect(blob_queries).to all(include(%q("channel" = 'status')))
          expect(json_response.index_by { |cp| cp['thread_ts'] }['ts-2']['checkpoint']['channel_values'])
            .to eq('status' => 'Running')
        end

        it 'returns no channel the header does not declare' do
          get api(path, user), params: { channels: 'goal' }, headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response[0]['checkpoint']['channel_values']).to eq({})
        end
      end

      it 'folds each checkpoint against only its own ancestor chain when batched' do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'c1', parent_ts: nil,
          channel_keys: %w[ui_chat_log])
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'c2', parent_ts: 'c1',
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', step_action: 'compaction',
          value: [{ 'content' => 'm1' }], thread_ts: 'c1')
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'm2' }], thread_ts: 'c2')

        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        by_ts = json_response.index_by { |cp| cp['thread_ts'] }
        # c2 sees its ancestor c1's blob; c1 must not see its descendant's.
        expect(by_ts['c2']['checkpoint']['channel_values']['ui_chat_log'])
          .to eq([{ 'content' => 'm1' }, { 'content' => 'm2' }])
        expect(by_ts['c1']['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'm1' }])
      end

      context 'when page-mates fold the same group-start snapshot' do
        let(:expected_contents) { { 'c1' => %w[seed], 'c2a' => %w[seed a], 'c2b' => %w[seed b] } }

        before do
          { 'c1' => nil, 'c2a' => 'c1', 'c2b' => 'c1' }.each do |thread_ts, parent_ts|
            create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: thread_ts, parent_ts: parent_ts,
              channel_keys: %w[ui_chat_log])
          end
          json_blob(channel: 'ui_chat_log', version: '1', step_action: 'compaction',
            value: [{ 'content' => 'seed' }], thread_ts: 'c1')
          json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'a' }], thread_ts: 'c2a')
          json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'b' }], thread_ts: 'c2b')
        end

        it 'decodes each blob once per page' do
          allow(::Gitlab::DuoWorkflow::ChannelValuesReconstructor).to receive(:decode).and_call_original

          get api(path, user), headers: workhorse_headers

          expect(::Gitlab::DuoWorkflow::ChannelValuesReconstructor).to have_received(:decode).exactly(3).times
        end

        it 'folds each checkpoint with only its own delta' do
          get api(path, user), headers: workhorse_headers

          contents = json_response.to_h do |cp|
            [cp['thread_ts'], cp['checkpoint']['channel_values']['ui_chat_log'].pluck('content')]
          end
          expect(contents).to eq(expected_contents)
        end

        it 'folds each compressed checkpoint with only its own delta' do
          get api(path, user), params: { accept_compressed: true }, headers: workhorse_headers

          contents = json_response.to_h do |cp|
            checkpoint = ::Gitlab::Json::SafeParser.parse(
              Zlib::Inflate.inflate(Base64.strict_decode64(cp['compressed_checkpoint']))
            )
            [cp['thread_ts'], checkpoint['channel_values']['ui_chat_log'].pluck('content')]
          end
          expect(contents).to eq(expected_contents)
        end
      end

      it 'batches checkpoint_writes into a single query regardless of the number of header-only checkpoints' do
        # accumulated_blobs_for still runs once per checkpoint (an accepted,
        # pre-existing cost shared with GraphQL's per-checkpoint reconstruction) --
        # this only asserts the checkpoint_writes half stays batched.
        9.times { |i| create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: "ts-#{i}") }

        recorder = ActiveRecord::QueryRecorder.new { get api(path, user), headers: workhorse_headers }

        writes_queries = recorder.log.count { |query| query.include?('duo_workflows_checkpoint_writes') }
        expect(writes_queries).to eq(1)
      end

      context 'when the workflow was not created with incremental checkpoints' do
        before do
          workflow.update!(incremental_checkpoints_enabled: false)
        end

        it 'keeps serving only the legacy table, ignoring header-only checkpoints' do
          legacy = create(:duo_workflows_checkpoint, workflow: workflow, thread_ts: 'ts-legacy')
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-header-only')

          get api(path, user), headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.pluck('id')).to eq([legacy.id.first])
        end
      end
    end
  end

  describe 'GET /ai/duo_workflows/workflows/:id/checkpoints/:checkpoint_id' do
    include_context 'with a workflow shared across examples'

    it 'returns the checkpoint' do
      checkpoint = create(:duo_workflows_checkpoint, workflow: workflow)
      checkpoint_write = create(:duo_workflows_checkpoint_write, thread_ts: checkpoint.thread_ts,
        workflow: checkpoint.workflow)
      path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"

      get api(path, user), headers: workhorse_headers
      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['id']).to eq(checkpoint.id.first)
      expect(json_response['thread_ts']).to eq(checkpoint.thread_ts)
      expect(json_response['parent_ts']).to eq(checkpoint.parent_ts)
      expect(json_response).to have_key('checkpoint')
      expect(json_response).to have_key('metadata')
      expect(json_response['checkpoint_writes'][0]['id']).to eq(checkpoint_write.id)
      expect(json_response).not_to have_key('compressed_checkpoint')
    end

    it "fails when request doesn't have workhorse headers" do
      checkpoint = create(:duo_workflows_checkpoint, workflow: workflow)
      create(:duo_workflows_checkpoint_write, thread_ts: checkpoint.thread_ts,
        workflow: checkpoint.workflow)
      path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"

      get api(path, user)

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    context 'when a checkpoint from a workflow belongs to a different user' do
      it 'returns 404' do
        workflow = create(:duo_workflows_workflow, project: project)
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow)
        create(:duo_workflows_checkpoint_write, thread_ts: checkpoint.thread_ts,
          workflow: checkpoint.workflow)
        path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"
        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with accept_compressed parameter' do
      it 'returns compressed checkpoint when accept_compressed is true' do
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow)
        create(:duo_workflows_checkpoint_write, thread_ts: checkpoint.thread_ts, workflow: checkpoint.workflow)
        path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"

        get api(path, user), params: { accept_compressed: true }, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:ok)

        compressed_data = json_response['compressed_checkpoint']
        decompressed = ::Gitlab::Json::SafeParser.parse(Zlib::Inflate.inflate(Base64.strict_decode64(compressed_data)))
        expect(decompressed).to eq(checkpoint.checkpoint)
        expect(json_response['checkpoint_writes']).to be_present
        expect(json_response).not_to have_key('checkpoint')
      end

      it 'returns uncompressed checkpoint when accept_compressed is false' do
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow)
        path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"

        get api(path, user), params: { accept_compressed: false }, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']).to eq(checkpoint.checkpoint)
        expect(json_response).not_to have_key('compressed_checkpoint')
      end
    end

    it 'serves a metadata-only flow its checkpoint without text' do
      keep_only_metadata!(workflow)
      checkpoint = create(:duo_workflows_checkpoint, :ui_chat_log, workflow: workflow)
      create(:duo_workflows_checkpoint_write, workflow: workflow, thread_ts: checkpoint.thread_ts,
        data: 'interrupt prompt')
      path = "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/#{checkpoint.id.first}"

      get api(path, user), headers: workhorse_headers

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to contain_exactly(
        a_hash_including('message_type' => 'user', 'content' => '', 'additional_context' => nil)
      )
      expect(json_response['metadata']).to eq({})
      expect(json_response['checkpoint_writes']).to eq([])

      get api(path, oauth_access_token: ai_workflows_oauth_token), headers: workhorse_headers

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to contain_exactly(
        a_hash_including('content' => '')
      )

      get api(path, oauth_access_token: flow_oauth_token), headers: workhorse_headers

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['checkpoint']).to eq(checkpoint.checkpoint)
      expect(json_response['checkpoint_writes']).to contain_exactly(a_hash_including('data' => 'interrupt prompt'))
    end
  end

  describe 'GET /ai/duo_workflows/workflows/:id/checkpoints/by_thread_ts' do
    include_context 'with a workflow shared across examples'

    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/checkpoints/by_thread_ts" }

    def json_blob(channel:, version:, value:, thread_ts:, step_action: 'conversation', current_thread: 0)
      create(:duo_workflows_checkpoint_blob, workflow: workflow, current_thread: current_thread,
        thread_ts: thread_ts, channel: channel, version: version, write_type: 'json',
        step_action: step_action, data: Zlib::Deflate.deflate(::Gitlab::Json.dump(value)))
    end

    it "fails when request doesn't have workhorse headers" do
      get api(path, user), params: { thread_ts: 'ts-1' }

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    context 'when a header exists for the thread_ts' do
      it 'serves a metadata-only flow its chat log without text' do
        keep_only_metadata!(workflow)
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1', current_thread: 0,
          parent_ts: nil, channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'model output' }], thread_ts: 'ts-1')

        get api(path, user), params: { thread_ts: 'ts-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to contain_exactly(
          a_hash_including('content' => '')
        )

        get api(path, oauth_access_token: flow_oauth_token), params: { thread_ts: 'ts-1' },
          headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'model output' }])
      end

      it 'folds a channel across the ancestor chain onto the slim header' do
        # Each checkpoint writes one blob per changed channel (the gateway emits one
        # version per channel per step), so the ui_chat_log deltas span two
        # checkpoints in the group; reconstruction folds them oldest-first.
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1',
          current_thread: 0, parent_ts: nil)
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'one' }], thread_ts: 'ts-1')

        header = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-2',
          current_thread: 0, parent_ts: 'ts-1', checkpoint: { 'v' => 1, 'channel_versions' => {} },
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'two' }], thread_ts: 'ts-2')
        checkpoint_write = create(:duo_workflows_checkpoint_write, thread_ts: 'ts-2', workflow: workflow)

        get api(path, user), params: { thread_ts: 'ts-2' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(header.id.first)
        expect(json_response['thread_ts']).to eq('ts-2')
        expect(json_response['checkpoint']['v']).to eq(1)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log'])
          .to eq([{ 'content' => 'one' }, { 'content' => 'two' }])
        expect(json_response['checkpoint_writes'][0]['id']).to eq(checkpoint_write.id)
      end

      it 'rebuilds channel_values inside the compressed checkpoint when accept_compressed is true' do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1', current_thread: 0,
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'one' }], thread_ts: 'ts-1')

        get api(path, user), params: { thread_ts: 'ts-1', accept_compressed: true }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        decompressed = ::Gitlab::Json::SafeParser.parse(
          Zlib::Inflate.inflate(Base64.strict_decode64(json_response['compressed_checkpoint']))
        )
        expect(decompressed['channel_values']['ui_chat_log']).to eq([{ 'content' => 'one' }])
        expect(json_response).not_to have_key('checkpoint')
      end

      it 'excludes blobs whose thread_ts is not on the checkpoint ancestor chain' do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-new', current_thread: 1,
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'old' }],
          thread_ts: 'ts-old', current_thread: 0)
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'current' }],
          thread_ts: 'ts-new', current_thread: 1)

        get api(path, user), params: { thread_ts: 'ts-new' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'current' }])
      end

      it 'reconstructs only the requested branch when a fork shares the current_thread group' do
        # ai-assist#2440 stop/retry: c1 forks into c2->c3 and c6->c7, all one group.
        # c1 opens the group with a full compaction snapshot; each step appends one.
        %w[c1 c2 c3 c6 c7].zip([nil, 'c1', 'c2', 'c1', 'c6']).each do |thread_ts, parent_ts|
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: thread_ts, parent_ts: parent_ts,
            channel_keys: %w[ui_chat_log])
        end

        json_blob(channel: 'ui_chat_log', version: '1', step_action: 'compaction',
          value: [{ 'content' => 'm1' }], thread_ts: 'c1')
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'm2' }], thread_ts: 'c2')
        json_blob(channel: 'ui_chat_log', version: '3', value: [{ 'content' => 'm3' }], thread_ts: 'c3')
        json_blob(channel: 'ui_chat_log', version: '2', value: [{ 'content' => 'm6' }], thread_ts: 'c6')
        json_blob(channel: 'ui_chat_log', version: '3', value: [{ 'content' => 'm7' }], thread_ts: 'c7')

        get api(path, user), params: { thread_ts: 'c7' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log'])
          .to eq([{ 'content' => 'm1' }, { 'content' => 'm6' }, { 'content' => 'm7' }])
      end

      it 'returns 404 when no header matches the thread_ts' do
        get api(path, user), params: { thread_ts: 'missing' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the header records no channel membership' do
      before_all do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1', current_thread: 0,
          channel_keys: nil)
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'blob' }], thread_ts: 'ts-1')
      end

      it 'serves the legacy row dual-written with it instead of folding the blobs' do
        legacy = create(:duo_workflows_checkpoint, workflow: workflow, thread_ts: 'ts-1', current_thread: 0,
          checkpoint: { 'v' => 1, 'channel_values' => { 'ui_chat_log' => [{ 'content' => 'legacy' }] } })

        get api(path, user), params: { thread_ts: 'ts-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(legacy.id.first)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'legacy' }])
      end

      # Fail visibly instead of folding a channel set the header cannot vouch for.
      it 'returns 404 when the legacy row is gone' do
        get api(path, user), params: { thread_ts: 'ts-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the workflow does not have incremental checkpoints enabled' do
      before do
        workflow.update!(incremental_checkpoints_enabled: false)
      end

      it 'still serves the reconstructed checkpoint because the gateway owns the read decision' do
        create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1', current_thread: 0,
          channel_keys: %w[ui_chat_log])
        json_blob(channel: 'ui_chat_log', version: '1', value: [{ 'content' => 'one' }], thread_ts: 'ts-1')

        get api(path, user), params: { thread_ts: 'ts-1' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['checkpoint']['channel_values']['ui_chat_log']).to eq([{ 'content' => 'one' }])
      end
    end
  end

  describe 'POST /ai/duo_workflows/workflows/:id/checkpoint_writes_batch' do
    let(:params) do
      {
        thread_ts: 'checkpoint_id',
        checkpoint_writes: [{ task: 'id', idx: 0, channel: 'channel', write_type: 'type', data: 'data' }]
      }
    end

    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/checkpoint_writes_batch" }

    it 'allows updating a workflow' do
      post api(path, user), params: params, headers: workhorse_headers

      expect(response).to have_gitlab_http_status(:success)
    end

    it "fails when request doesn't have workhorse headers" do
      post api(path, user), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    context 'with namespace-level chat workflow' do
      let(:workflow_definition) { 'chat' }
      let(:container_params) { { namespace_id: group.id } }

      it 'allows updating a workflow' do
        expect(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :agentic_chat).and_return(true)

        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:success)
      end
    end

    context 'with a workflow belonging to a different user' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it 'returns 404' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with invalid input' do
      let(:params) do
        {
          thread_ts: 'checkpoint_id',
          checkpoint_writes: [{ task: '', idx: 0, channel: 'channel', write_type: 'type', data: 'data' }]
        }
      end

      it 'returns bad request' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(response.body).to eq({ message: "400 Bad request - Validation failed: Task can't be blank" }.to_json)
      end
    end

    context 'with a finished workflow' do
      before do
        workflow.update!(status: Ai::DuoWorkflows::Workflow.state_machines[:status].states[:finished].value)
      end

      it 'returns bad request' do
        post api(path, user), params: params, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(response.body).to eq(
          { message: "400 Bad request - Cannot write checkpoints to a finished session" }.to_json
        )
      end
    end
  end

  describe 'POST /ai/duo_workflows/workflows/:id/events' do
    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/events" }
    let(:correlation_id) { nil }
    let(:params) do
      {
        event_type: 'message',
        message: 'Hello, World!',
        correlation_id: correlation_id
      }
    end

    context 'when success' do
      it 'creates a new event' do
        expect do
          post api(path, user), params: params, headers: workhorse_headers
          expect(response).to have_gitlab_http_status(:created)
        end.to change { workflow.events.count }.by(1)

        created_event = Ai::DuoWorkflows::Event.last
        expect(json_response['id']).to eq(created_event.id)
        expect(json_response['event_type']).to eq('message')
        expect(json_response['message']).to eq('Hello, World!')
        expect(json_response['event_status']).to eq('queued')
        expect(created_event.project_id).to eq(project.id)
      end

      context 'when authenticated with a token that has the ai_workflows scope' do
        it 'is successful' do
          expect do
            post api(path, oauth_access_token: ai_workflows_oauth_token), params: params, headers: workhorse_headers
            expect(response).to have_gitlab_http_status(:created)
          end.to change { workflow.events.count }.by(1)
        end

        it "fails when creating an event for another user's remote execution workflow" do
          other_user = create(:user, maintainer_of: project)
          other_workflow = create(:duo_workflows_workflow, user: other_user, project: project, environment: :web,
            workflow_definition: :convert_to_gitlab_ci)
          event_path = "/ai/duo_workflows/workflows/#{other_workflow.id}/events"

          post api(event_path, oauth_access_token: ai_workflows_oauth_token), params: params, headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when correlation_id is provided' do
        let(:correlation_id) { '123e4567-e89b-12d3-a456-426614174000' }

        it 'creates an event with the provided correlation_id' do
          expect do
            post api(path, oauth_access_token: ai_workflows_oauth_token), params: params, headers: workhorse_headers
            expect(response).to have_gitlab_http_status(:created)
          end.to change { workflow.events.count }.by(1)
          expect(json_response['correlation_id']).to eq(correlation_id)
        end
      end

      context 'with namespace-level chat workflow' do
        let(:workflow_definition) { 'chat' }
        let(:container_params) { { namespace_id: group.id } }

        it 'allows updating a workflow' do
          expect(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :agentic_chat).and_return(true)

          post api(path, user), params: params, headers: workhorse_headers

          created_event = Ai::DuoWorkflows::Event.last
          expect(created_event.namespace_id).to eq(group.id)
        end
      end

      context 'when an invalid correlation_id is provided' do
        let(:correlation_id) { 'invalid_id' }

        it 'rejects an invalid correlation_id' do
          post api(path, user), params: params, headers: workhorse_headers
          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error']).to include('correlation_id is invalid')
        end
      end
    end

    context 'when required parameters are missing' do
      it 'returns bad request when event_type is missing' do
        post api(path, user), params: params.except(:event_type), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("event_type is missing")
      end

      it 'returns bad request when message is missing' do
        post api(path, user), params: params.except(:message), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("message is missing")
      end
    end

    context 'when invalid event_type is provided' do
      it 'returns bad request' do
        post api(path, user), params: params.merge(event_type: 'invalid_event_type'), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("event_type does not have a valid value")
      end
    end

    context 'when event_type is mailbox_message' do
      it 'returns bad request' do
        expect do
          post api(path, user), params: params.merge(event_type: 'mailbox_message'), headers: workhorse_headers
        end.not_to change { workflow.events.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("event_type does not have a valid value")
      end
    end

    context 'with a workflow belonging to a different user' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it 'returns 404' do
        post api(path, user), params: params, headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'GET /ai/duo_workflows/workflows/:id/events' do
    include_context 'with a workflow shared across examples'

    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/events" }

    it 'returns queued events for the workflow' do
      event1 = create(:duo_workflows_event, workflow: workflow, event_status: :queued)
      event2 = create(:duo_workflows_event, workflow: workflow, event_status: :queued)

      get api(path, user), headers: workhorse_headers
      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.size).to eq(2)
      expect(json_response.map { |e| e['id'] }).to contain_exactly(event1.id, event2.id)
      expect(json_response.map { |e| e['event_status'] }).to all(eq('queued'))
    end

    it 'returns empty array if no queued events' do
      create(:duo_workflows_event, workflow: workflow, event_status: :delivered)

      get api(path, user), headers: workhorse_headers
      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to be_empty
    end

    context 'with mailbox messages' do
      let_it_be(:queued_event) { create(:duo_workflows_event, workflow: workflow) }
      let_it_be(:queued_messages) { create_list(:duo_workflows_event, 2, :mailbox_message, workflow: workflow) }
      let_it_be(:consumed_message) do
        create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :consumed)
      end

      let_it_be(:returned_message) do
        create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :returned)
      end

      it 'leaves them out by default' do
        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to contain_exactly(queued_event.id)
      end

      it 'returns only the queued ones in creation order when event_type is mailbox_message' do
        get api(path, user), params: { event_type: 'mailbox_message' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to eq(queued_messages.map(&:id))
        expect(json_response.first).to include(
          'correlation_id' => queued_messages.first.correlation_id,
          'event_type' => 'mailbox_message',
          'event_status' => 'queued',
          'message' => queued_messages.first.message
        )
      end

      it 'returns bad request for another event_type' do
        get api(path, user), params: { event_type: 'message' }, headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("event_type does not have a valid value")
      end

      context 'when the load balancing session is observed' do
        let(:lb_session) do
          ::Gitlab::Database::LoadBalancing::SessionMap.current(::Ai::DuoWorkflows::Workflow.load_balancer)
        end

        before do
          allow(::Gitlab::Database::LoadBalancing::SessionMap).to receive(:current).and_call_original
          allow(::Gitlab::Database::LoadBalancing::SessionMap)
            .to receive(:current).with(::Ai::DuoWorkflows::Workflow.load_balancer).and_return(lb_session)
        end

        it 'reads the mailbox messages on the primary, which a replica that is behind would not show' do
          expect(lb_session).to receive(:use_primary).once.and_call_original

          get api(path, user), params: { event_type: 'mailbox_message' }, headers: workhorse_headers

          expect(json_response.pluck('id')).to eq(queued_messages.map(&:id))
        end

        it 'does not force the primary for the other events' do
          expect(lb_session).not_to receive(:use_primary)

          get api(path, user), headers: workhorse_headers

          expect(json_response.pluck('id')).to contain_exactly(queued_event.id)
        end
      end

      context 'when the flow keeps only metadata' do
        before do
          keep_only_metadata!(workflow)
        end

        it 'serves the owner ai_workflows token, as direct_access mints it, no message text' do
          token = create(:oauth_access_token, user: user, scopes: %w[ai_workflows mcp])

          get api(path, oauth_access_token: token), params: { event_type: 'mailbox_message' },
            headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to eq(queued_messages.map do |message|
            { 'id' => message.id, 'correlation_id' => message.correlation_id, 'event_type' => 'mailbox_message',
              'event_status' => 'queued', 'message' => '' }
          end)
          expect(queued_messages.map { |message| message.reload.message }).to all(be_present)
        end

        it 'serves the session the message text, which it starts the turn from' do
          get api(path, oauth_access_token: flow_oauth_token), params: { event_type: 'mailbox_message' },
            headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.pluck('id')).to eq(queued_messages.map(&:id))
          expect(json_response.pluck('message')).to eq(queued_messages.map(&:message))
        end
      end
    end

    context 'with a workflow belonging to a different user' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it 'returns 404' do
        get api(path, user), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'PUT /ai/duo_workflows/workflows/:id/events/:event_id' do
    let(:event) { create(:duo_workflows_event, workflow: workflow, event_status: :queued) }
    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/events/#{event.id}" }
    let(:params) { { event_status: 'delivered' } }

    context 'when success' do
      include_context 'with a workflow shared across examples'

      let_it_be_with_reload(:event) { create(:duo_workflows_event, workflow: workflow, event_status: :queued) }

      it 'updates the event status' do
        put api(path, user), params: params
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(event.id)
        expect(json_response['event_status']).to eq('delivered')
        expect(event.reload.event_status).to eq('delivered')
      end

      context 'when authenticated with a token that has the ai_workflows scope' do
        it 'is successful' do
          put api(path, oauth_access_token: ai_workflows_oauth_token), params: params
          expect(response).to have_gitlab_http_status(:ok)
        end
      end
    end

    context 'when invalid event_status is provided' do
      it 'returns bad request' do
        put api(path, user), params: { event_status: 'InvalidStatus' }
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include("event_status does not have a valid value")
      end
    end

    context 'when the event does not exist' do
      let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}/events/0" }

      it 'returns 404' do
        put api(path, user), params: params
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with a workflow belonging to a different user' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it 'returns 404' do
        put api(path, user), params: params
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with an event belonging to a different workflow' do
      let(:other_workflow) { create(:duo_workflows_workflow, user: user, project: project) }
      let(:event) { create(:duo_workflows_event, workflow: other_workflow) }

      it 'returns 404' do
        put api(path, user), params: params
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with a mailbox message' do
      let(:event) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }

      it 'returns 404' do
        put api(path, user), params: params

        expect(response).to have_gitlab_http_status(:not_found)
        expect(event.reload).to be_queued
      end
    end
  end

  describe 'GET /ai/duo_workflows/workflows/:id' do
    include_context 'with a workflow shared across examples'

    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}" }

    before do
      allow(Gitlab::AiGateway)
        .to receive(:public_headers)
        .with(hash_including(user: user, ai_feature_name: :duo_workflow,
          unit_primitive_name: :duo_agent_platform))
        .and_return({ 'x-gitlab-enabled-feature-flags' => 'test-feature' })
    end

    it 'returns the Ai::DuoWorkflows::Workflow' do
      get api(path, user), headers: workhorse_headers

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['id']).to eq(workflow.id)
      expect(json_response['project_id']).to eq(project.id)
      expect(json_response['agent_privileges']).to eq(workflow.agent_privileges)
      expect(json_response['agent_privileges_names']).to eq(["read_write_files"])
      expect(json_response['pre_approved_agent_privileges']).to eq(workflow.pre_approved_agent_privileges)
      expect(json_response['pre_approved_agent_privileges_names']).to eq(["read_write_files"])
      expect(json_response['allow_agent_to_request_user']).to be(true)
      expect(json_response['mcp_enabled']).to be(true)
      expect(json_response['incremental_checkpoints_enabled']).to be(true)
      expect(json_response['gitlab_url']).to eq(Gitlab.config.gitlab.url)
      expect(json_response['status']).to eq("created")
      expect(json_response['summary']).to eq(workflow.summary)
      expect(json_response['title']).to eq(workflow.title)
      expect(json_response['ai_catalog_item_version_id']).to eq(ai_catalog_item_version.id)
      expect(json_response).to include('service_account_id' => nil)
      expect(response.headers['X-Gitlab-Enabled-Feature-Flags']).to include('test-feature')
    end

    context 'with the duo_workflow_target_tool_governance feature flag' do
      # Undoes the outer stub, whose fixed headers would hide the pushed flags.
      before do
        allow(Gitlab::AiGateway).to receive(:public_headers).and_call_original
      end

      it 'is pushed when enabled for the top-level group of the session' do
        stub_feature_flags(duo_workflow_target_tool_governance: workflow.resource_parent.root_ancestor)

        get api(path, user), headers: workhorse_headers

        expect(response.headers['X-Gitlab-Enabled-Feature-Flags']).to include('duo_workflow_target_tool_governance')
      end

      it 'is not pushed when enabled only for another top-level group' do
        stub_feature_flags(duo_workflow_target_tool_governance: create(:group))

        get api(path, user), headers: workhorse_headers

        expect(response.headers['X-Gitlab-Enabled-Feature-Flags'].to_s)
          .not_to include('duo_workflow_target_tool_governance')
      end
    end

    context 'when the workflow has a service account' do
      before do
        workflow.update_column(:service_account_id, flow_service_account.id)
      end

      it 'returns the service account ID' do
        get api(path, user), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['service_account_id']).to eq(flow_service_account.id)
      end
    end

    it "fails when request doesn't have workhorse headers" do
      get api(path, user)

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    context 'when authenticated with a token that has the ai_workflows scope' do
      it 'returns the Ai::DuoWorkflows::Workflow' do
        get api(path, oauth_access_token: ai_workflows_oauth_token), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(workflow.id)
      end
    end

    context 'when authenticated with a composite identity token' do
      let(:service_account) do
        create(:user, :service_account, developer_of: workflow.project, composite_identity_enforced: true)
      end

      let(:composite_oauth_token) do
        create(:oauth_access_token, user: service_account, scopes: ['ai_workflows', "user:#{user.id}"])
      end

      before do
        allow(Gitlab::AiGateway).to receive(:public_headers)
          .with(hash_including(user: service_account, ai_feature_name: :duo_workflow,
            unit_primitive_name: :duo_agent_platform))
          .and_return({})
      end

      it 'returns the Ai::DuoWorkflows::Workflow' do
        get api(path, oauth_access_token: composite_oauth_token), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(workflow.id)
      end
    end

    context 'when the workflow run calls with its service account token' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: user, project: project,
          service_account: flow_service_account, billing_subject: billing_subject)
      end

      before do
        allow(Gitlab::AiGateway).to receive(:public_headers).and_return({})
      end

      context 'when billed to the person' do
        let(:billing_subject) { :person }

        it 'bills the workflow user' do
          get api(path, oauth_access_token: flow_oauth_token), headers: workhorse_headers

          expect(Gitlab::AiGateway).to have_received(:public_headers).with(hash_including(subject: user))
        end
      end

      context 'when billed to the service account' do
        let(:billing_subject) { :service_account }

        it 'bills the service account' do
          get api(path, oauth_access_token: flow_oauth_token), headers: workhorse_headers

          expect(Gitlab::AiGateway).to have_received(:public_headers)
            .with(hash_including(subject: flow_service_account))
        end
      end
    end

    context 'when duo_features_enabled settings is turned off' do
      before do
        workflow.project.project_setting.update!(duo_features_enabled: false)
        workflow.project.reload
      end

      it 'returns forbidden' do
        get api(path, user), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'with a workflow belonging to a different user' do
      let(:workflow) { create(:duo_workflows_workflow) }

      it 'returns 404' do
        get api(path, user), headers: workhorse_headers
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when a Reporter owns a client-executed workflow' do
      let_it_be(:reporter) { create(:user, reporter_of: project) }
      let_it_be(:reporter_oauth_token) { create(:oauth_access_token, user: reporter, scopes: [:ai_workflows]) }
      let(:workflow) do
        create(:duo_workflows_workflow, user: reporter, project: project, execution_mode: :client,
          workflow_definition: 'developer/v1')
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(false)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :agentic_chat).and_return(true)
        allow(Gitlab::AiGateway).to receive(:public_headers).and_return({})
      end

      it 'returns the Ai::DuoWorkflows::Workflow' do
        get api(path, oauth_access_token: reporter_oauth_token), headers: workhorse_headers

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['id']).to eq(workflow.id)
      end

      context 'when the workflow is not client-executed' do
        let(:workflow) { create(:duo_workflows_workflow, user: reporter, project: project, execution_mode: nil) }

        it 'returns forbidden' do
          get api(path, oauth_access_token: reporter_oauth_token), headers: workhorse_headers

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end
    end
  end

  describe 'PATCH /ai/duo_workflows/workflows/:id' do
    let(:path) { "/ai/duo_workflows/workflows/#{workflow.id}" }

    context 'when a Reporter owns a client-executed workflow' do
      let_it_be(:reporter) { create(:user, reporter_of: project) }
      let_it_be(:reporter_oauth_token) { create(:oauth_access_token, user: reporter, scopes: [:ai_workflows]) }
      let(:workflow) do
        create(:duo_workflows_workflow, user: reporter, project: project, execution_mode: :client,
          workflow_definition: 'developer/v1')
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(false)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :agentic_chat).and_return(true)
      end

      it 'updates the workflow status' do
        patch api(path, oauth_access_token: reporter_oauth_token), params: { status_event: 'start' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(workflow.reload.status_name).to eq(:running)
      end

      it 'answers service unavailable when a stop cannot return the mailbox messages in time', :aggregate_failures do
        workflow.start
        allow(::Ai::DuoWorkflows::Event).to receive(:queued_mailbox_messages).and_raise(ActiveRecord::LockWaitTimeout)

        patch api(path, oauth_access_token: reporter_oauth_token), params: { status_event: 'stop' }

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(json_response['message']).to eq(::Ai::DuoWorkflows::UpdateWorkflowStatusService::DATABASE_BUSY_ERROR)
        expect(workflow.reload.status_name).to eq(:running)
      end

      it 'records api_reported as the drop_reason when dropping' do
        patch api(path, oauth_access_token: reporter_oauth_token), params: { status_event: 'drop' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(workflow.reload.drop_reason).to eq('api_reported')
      end

      context 'when dropping with a drop_reason the service names' do
        using RSpec::Parameterized::TableSyntax

        where(:sent_reason) { %w[token_rejected tool_rules_unavailable] }

        with_them do
          it 'records it' do
            patch api(path, oauth_access_token: reporter_oauth_token),
              params: { status_event: 'drop', drop_reason: sent_reason }

            expect(response).to have_gitlab_http_status(:ok)
            expect(workflow.reload).to have_attributes(status_name: :failed, drop_reason: sent_reason)
          end
        end
      end

      context 'when dropping with a drop_reason the service may not name' do
        using RSpec::Parameterized::TableSyntax

        where(:sent_reason) { ['job_failed', ''] }

        with_them do
          it 'still drops the workflow and records api_reported' do
            patch api(path, oauth_access_token: reporter_oauth_token),
              params: { status_event: 'drop', drop_reason: sent_reason }

            expect(response).to have_gitlab_http_status(:ok)
            expect(workflow.reload).to have_attributes(status_name: :failed, drop_reason: 'api_reported')
          end
        end
      end

      it 'ignores a drop_reason sent with an event other than drop' do
        patch api(path, oauth_access_token: reporter_oauth_token),
          params: { status_event: 'start', drop_reason: 'token_rejected' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(workflow.reload).to have_attributes(status_name: :running, drop_reason: nil)
      end
    end

    context 'when retrying a stopped session from a pipeline' do
      before do
        workflow.update!(
          environment: :ambient,
          status: ::Ai::DuoWorkflows::Workflow.state_machines[:status].states[:stopped].value
        )
      end

      it 'returns bad request and keeps the session stopped', :aggregate_failures do
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        expect { patch api(path, user), params: { status_event: 'retry' } }.not_to change { Note.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Can not retry workflow that has status stopped')
        expect(workflow.reload.status_name).to eq(:stopped)
      end
    end

    context 'when update workflow status service returns error' do
      before do
        allow_next_instance_of(::Ai::DuoWorkflows::UpdateWorkflowStatusService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(reason: :bad_request,
            message: 'Cannot update workflow status'))
        end
      end

      it 'returns http error status and error message' do
        patch api(path, user), params: { status_event: "finish" }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Cannot update workflow status')
      end
    end

    context 'when update workflow status service returns success' do
      before do
        allow_next_instance_of(::Ai::DuoWorkflows::UpdateWorkflowStatusService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: { workflow: workflow },
            message: 'Workflow status updated'))
        end
      end

      it 'returns http status ok' do
        patch api(path, user), params: { status_event: "finish" }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['workflow']['id']).to eq(workflow.id)
      end
    end

    context 'when duo_features_enabled settings is turned off' do
      before do
        workflow.project.project_setting.update!(duo_features_enabled: false)
        workflow.project.reload
      end

      it 'returns forbidden' do
        patch api(path, user), params: { status_event: "finish" }

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the flow feature flag is off for the root namespace', :saas_gitlab_com_subscriptions do
      let(:workflow_definition) { ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE }

      before do
        stub_feature_flags(bl_security_analyzer: false)
      end

      it 'still lets the session be dropped' do
        patch api(path, user), params: { status_event: 'drop' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(workflow.reload.status_name).to eq(:failed)
      end
    end

    context 'when the user can read but not update the workflow' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, workflow).and_return(false)
      end

      it 'returns forbidden' do
        patch api(path, user), params: { status_event: 'finish' }

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end

  describe 'POST /ai/duo_workflows/revoke_token' do
    let(:path) { "/ai/duo_workflows/revoke_token" }

    context 'when service returns an error with :invalid_token_ownership reason' do
      it 'returns forbidden status' do
        allow_next_instance_of(::Ai::DuoWorkflows::RevokeTokenService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(
            reason: :invalid_token_ownership,
            message: 'Invalid token ownership'
          ))
        end

        post api(path, oauth_access_token: ai_workflows_oauth_token), params: { token: ai_workflows_oauth_token.token }
        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('Invalid token ownership')
      end
    end

    context 'when service returns an error with :insufficient_token_scope reason' do
      it 'returns forbidden status' do
        allow_next_instance_of(::Ai::DuoWorkflows::RevokeTokenService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(
            reason: :insufficient_token_scope,
            message: 'Insufficient token scope'
          ))
        end

        post api(path, oauth_access_token: ai_workflows_oauth_token), params: { token: ai_workflows_oauth_token.token }
        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('Insufficient token scope')
      end
    end

    context 'when service returns an error with :failed_to_revoke reason' do
      it 'returns unprocessable entity status' do
        allow_next_instance_of(::Ai::DuoWorkflows::RevokeTokenService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(
            reason: :failed_to_revoke,
            message: 'Could not revoke token'
          ))
        end

        post api(path, oauth_access_token: ai_workflows_oauth_token), params: { token: ai_workflows_oauth_token.token }
        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['message']).to eq('Could not revoke token')
      end
    end

    context 'when service returns success' do
      it 'returns ok status with the response payload' do
        allow_next_instance_of(::Ai::DuoWorkflows::RevokeTokenService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: {}, message: 'Token revoked'))
        end

        post api(path, oauth_access_token: ai_workflows_oauth_token), params: { token: ai_workflows_oauth_token.token }
        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq({})
      end
    end
  end
end
