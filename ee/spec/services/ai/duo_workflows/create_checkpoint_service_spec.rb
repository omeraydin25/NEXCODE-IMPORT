# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Ai::DuoWorkflows::CreateCheckpointService, feature_category: :duo_agent_platform do
  describe '#execute' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be_with_refind(:workflow) { create(:duo_workflows_workflow, project: project) }
    let(:thread_ts) { Gitlab::Utils.uuid_v7 }
    let(:parent_ts) { Gitlab::Utils.uuid_v7 }
    let(:metadata) { { another_key: 'another value' } }
    let(:channel_blobs) { nil }
    let(:params) do
      { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' }, metadata: metadata,
        channel_blobs: channel_blobs }
    end

    before do
      allow(GraphqlTriggers).to receive(:workflow_events_updated)
    end

    subject(:execute) do
      described_class
        .new(workflow: workflow, params: params)
        .execute
    end

    it 'creates a new checkpoint' do
      expect { execute }.to change { workflow.reload.checkpoints.count }.by(1)
      expect(execute[:checkpoint]).to be_a(Ai::DuoWorkflows::Checkpoint)
      expect(execute[:checkpoint].workflow).to eq(workflow)
      expect(execute[:checkpoint].project).to eq(project)
      expect(execute[:checkpoint].thread_ts).to eq(thread_ts)
      expect(execute[:checkpoint].parent_ts).to eq(parent_ts)
      expect(execute[:checkpoint].checkpoint).to eq({ 'key' => 'value' })
      expect(execute[:checkpoint].metadata).to eq({ 'another_key' => 'another value' })
      expect(GraphqlTriggers).to have_received(:workflow_events_updated).with(execute[:checkpoint])
    end

    context 'with messaging progress delivery' do
      context 'when the workflow is not messaging-triggered' do
        it 'does not enqueue a progress delivery', :aggregate_failures do
          expect(Ai::Messaging::ProgressDeliveryWorker).not_to receive(:perform_in)
          expect(Ai::Messaging::ChildSessionCardWorker).not_to receive(:perform_in)

          execute
        end
      end

      context 'when a messaging workflow whose adapter streams live progress' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, messaging_callback_context: { 'adapter' => 'slack' })
        end

        it 'enqueues a debounced progress delivery' do
          expect(Ai::Messaging::ProgressDeliveryWorker)
            .to receive(:perform_in)
            .with(Ai::Messaging::ProgressDeliveryWorker::DEBOUNCE_INTERVAL, workflow.id)

          execute
        end
      end

      context 'when a messaging workflow whose adapter does not stream live progress' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, messaging_callback_context: { 'adapter' => 'unknown' })
        end

        it 'does not enqueue a progress delivery' do
          expect(Ai::Messaging::ProgressDeliveryWorker).not_to receive(:perform_in)

          execute
        end
      end

      context 'when a delegated session' do
        let_it_be(:user) { create(:user) }
        let(:parent_context) { { 'adapter' => 'slack', 'channel_id' => 'C1' } }
        let(:parent) do
          create(:duo_workflows_workflow, user: user, project: project, messaging_callback_context: parent_context)
        end

        let(:workflow) do
          create(:duo_workflows_workflow, user: user, project: project, trigger_source: :flow,
            parent_workflow: parent)
        end

        it "enqueues a debounced update of its card on the parent's surface", :aggregate_failures do
          expect(Ai::Messaging::ChildSessionCardWorker)
            .to receive(:perform_in)
            .with(Ai::Messaging::ChildSessionCardWorker::DEBOUNCE_INTERVAL, workflow.id)
          expect(Ai::Messaging::ProgressDeliveryWorker).not_to receive(:perform_in)

          execute
        end

        context "when the parent's surface does not show delegated sessions" do
          let(:parent_context) { { 'adapter' => 'gitlab_duo_note' } }

          it 'enqueues nothing' do
            expect(Ai::Messaging::ChildSessionCardWorker).not_to receive(:perform_in)

            execute
          end
        end

        context 'when resolving the parent fails' do
          before do
            allow(Ai::Messaging::ChildSession).to receive(:relayed?).and_raise(ActiveRecord::StatementInvalid)
            allow(Gitlab::ErrorTracking).to receive(:track_exception)
          end

          it 'still saves the checkpoint', :aggregate_failures do
            expect(execute).to be_success
            expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          end
        end
      end
    end

    context 'when namespace-level workflow' do
      let_it_be_with_refind(:workflow) { create(:duo_workflows_workflow, namespace: group) }

      it 'creates a new checkpoint' do
        expect { execute }.to change { workflow.reload.checkpoints.count }.by(1)
        expect(execute[:checkpoint]).to be_a(Ai::DuoWorkflows::Checkpoint)
        expect(execute[:checkpoint].workflow).to eq(workflow)
        expect(execute[:checkpoint].namespace).to eq(group)
      end
    end

    describe 'consuming mailbox messages', :aggregate_failures do
      let(:message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }
      let(:consumed_message_ids) { [message.correlation_id] }
      let(:params) do
        { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { 'v' => 1 }, metadata: metadata,
          consumed_message_ids: consumed_message_ids }
      end

      def stored_checkpoints
        workflow.incremental_checkpoints_enabled? ? workflow.checkpoint_headers.count : workflow.checkpoints.count
      end

      where(incremental: [true, false])

      with_them do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, incremental_checkpoints_enabled: incremental)
        end

        it 'consumes the message with the checkpoint' do
          expect { execute }.to change { stored_checkpoints }.by(1)

          expect(execute).to be_success
          expect(message.reload).to be_consumed
        end

        it 'logs that the save consumed messages, without their IDs or text' do
          allow(Gitlab::AppLogger).to receive(:info)

          execute

          expect(Gitlab::AppLogger).to have_received(:info).with({
            Labkit::Fields::CLASS_NAME => described_class.name,
            'message' => 'Duo Workflow checkpoint consumed mailbox messages',
            Labkit::Fields::DUO_WORKFLOW_ID => workflow.id,
            'consumed_message_ids_count' => 1
          })
        end

        # The checkpoint writes lock the workflow row. The messages must be locked after it.
        it 'locks the messages after it has written the checkpoint' do
          # The service is made first: the recorder must not see the inserts of the lazy `let` records.
          service = described_class.new(workflow: workflow, params: params)
          queries = ActiveRecord::QueryRecorder.new { service.execute }.log
          lock = queries.index { |query| query.include?('FOR NO KEY UPDATE') }

          expect(queries.first(lock).grep(/\AINSERT INTO/)).not_to be_empty
          expect(queries.drop(lock).grep(/\AINSERT INTO/)).to be_empty
        end

        it 'accepts the same save again' do
          2.times { expect(described_class.new(workflow: workflow, params: params).execute).to be_success }

          expect(message.reload).to be_consumed
          expect(stored_checkpoints).to eq(2)
        end

        context 'when a named message was returned' do
          let(:consumed_message_ids) do
            [message.correlation_id,
              create(:duo_workflows_event, :mailbox_message, workflow: workflow, event_status: :returned)
                .correlation_id]
          end

          it 'answers with a conflict, stores no checkpoint and consumes no message' do
            expect { execute }.to not_change { stored_checkpoints }

            expect(execute).to be_error
            expect(execute.http_status).to eq(:conflict)
            expect(message.reload).to be_queued
            expect(GraphqlTriggers).not_to have_received(:workflow_events_updated)
          end

          it 'logs that the save was refused, without the IDs or text of the messages' do
            allow(Gitlab::AppLogger).to receive(:info)

            execute

            expect(Gitlab::AppLogger).to have_received(:info).with({
              Labkit::Fields::CLASS_NAME => described_class.name,
              'message' => 'Duo Workflow checkpoint refused: a named mailbox message is not consumable',
              Labkit::Fields::DUO_WORKFLOW_ID => workflow.id,
              'consumed_message_ids_count' => 2
            })
            expect(Gitlab::AppLogger).not_to have_received(:info)
              .with(hash_including('message' => 'Duo Workflow checkpoint consumed mailbox messages'))
          end
        end

        context 'when an ID has upper-case letters' do
          let(:consumed_message_ids) { [message.correlation_id.upcase] }

          it 'consumes the message with the checkpoint' do
            expect { execute }.to change { stored_checkpoints }.by(1)

            expect(execute).to be_success
            expect(message.reload).to be_consumed
          end
        end

        # The transaction is committed when the workflow attributes are written.
        context 'when a step after the commit fails' do
          let(:params) do
            super().merge(model_metadata_json: 'a' * (Ai::DuoWorkflows::Workflow::MODEL_METADATA_JSON_MAX_LENGTH + 1))
          end

          it 'answers with success, keeps the checkpoint and the consumed message, and tracks the failure' do
            workflow.update_column(:updated_at, 2.hours.ago)
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(ActiveRecord::RecordInvalid), workflow_id: workflow.id)

            expect { execute }.to change { stored_checkpoints }.by(1).and change { workflow.reload.updated_at }

            expect(execute).to be_success
            expect(message.reload).to be_consumed
            expect(workflow.reload.model_metadata_json).to be_blank
            expect(GraphqlTriggers).to have_received(:workflow_events_updated)
          end
        end

        context 'when the database cannot lock the messages in time' do
          where(:exception) do
            [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked]
          end

          with_them do
            before do
              allow(Ai::DuoWorkflows::Event).to receive(:consume_mailbox_messages)
                .and_raise(exception, 'PG::Error: ERROR: canceling statement')
            end

            it 'answers with service unavailable and a fixed message, and stores nothing' do
              expect(Gitlab::ErrorTracking).to receive(:track_exception)
                .with(an_instance_of(exception), workflow_id: workflow.id)

              expect { execute }.to not_change { stored_checkpoints }

              expect(execute).to be_error
              expect(execute.http_status).to eq(:service_unavailable)
              expect(execute.message).to eq('The checkpoint was not stored because the database was busy. Try again.')
              expect(message.reload).to be_queued
              expect(GraphqlTriggers).not_to have_received(:workflow_events_updated)
            end
          end
        end

        context 'when the checkpoint write, and not the message lock, times out' do
          where(:exception) do
            [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked]
          end

          with_them do
            before do
              allow(Ai::DuoWorkflows::Checkpoint).to receive(:new).and_wrap_original do |original, *args|
                original.call(*args).tap do |checkpoint|
                  allow(checkpoint).to receive(incremental ? :valid? : :save)
                    .and_raise(exception, 'PG::Error: ERROR: canceling statement')
                end
              end
            end

            it 'answers with a bad request as before, and consumes no message' do
              expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

              expect(execute.http_status).to eq(:bad_request)
              expect(message.reload).to be_queued
            end
          end
        end

        context 'when the checkpoint is invalid' do
          let(:thread_ts) { '' }

          it 'answers with a bad request and consumes no message' do
            expect { execute }.to not_change { stored_checkpoints }

            expect(execute.http_status).to eq(:bad_request)
            expect(message.reload).to be_queued
          end
        end

        context 'when no message is named' do
          where(:consumed_message_ids) { [[nil], [[]]] }

          with_them do
            it 'stores the checkpoint, consumes no message and logs nothing about messages' do
              message
              allow(Gitlab::AppLogger).to receive(:info)

              expect { execute }.to change { stored_checkpoints }.by(1)
              expect(message.reload).to be_queued
              expect(Gitlab::AppLogger).not_to have_received(:info)
                .with(hash_including('message' => a_string_including('mailbox message')))
            end
          end
        end
      end

      context 'when a blob fails to decode' do
        let(:workflow) { create(:duo_workflows_workflow, project: project, incremental_checkpoints_enabled: true) }
        let(:params) do
          super().merge(channel_blobs: [{ channel: 'messages', version: '1', write_type: 'json',
                                          step_action: 'conversation', data: 'not base64' }])
        end

        it 'answers with a bad request and consumes no message' do
          expect { execute }.to not_change { stored_checkpoints }

          expect(execute.http_status).to eq(:bad_request)
          expect(message.reload).to be_queued
        end
      end
    end

    context 'when there is invalid params' do
      let(:thread_ts) { '' }

      it 'returns an error' do
        expect(execute[:status]).to eq(:error)
        expect(execute[:message].to_s).to include("can't be blank")
        expect(GraphqlTriggers).not_to have_received(:workflow_events_updated).with(execute[:checkpoint])
      end
    end

    describe 'setting goal when first checkpoint' do
      let(:goal) { 'Hello, World!' }
      let(:checkpoint) do
        {
          "channel_values" => {
            "__start__" => {
              "goal" => goal
            }
          }
        }
      end

      let(:params) { { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata } }

      context 'when first checkpoint' do
        it 'updates the workflows goal to be new goal' do
          expect { execute }.to change { workflow.reload.goal }.to('Hello, World!')
        end

        context 'when goal is nil' do
          let(:goal) { nil }

          it 'does not update the workflows goal' do
            expect { execute }.to not_change { workflow.reload.goal }
          end
        end

        context 'when goal is blank' do
          let(:goal) { '' }

          it 'does not update the workflows goal' do
            expect { execute }.to not_change { workflow.reload.goal }
          end
        end

        context 'when goal field is not present' do
          let(:checkpoint) do
            {
              "channel_values" => {
                "__start__" => {
                  "another_goal" => goal
                }
              }
            }
          end

          it 'does not update the workflows goal' do
            expect { execute }.to not_change { workflow.reload.goal }
          end
        end

        context 'when __start__ is absent' do
          let(:checkpoint) do
            {
              "channel_values" => {}
            }
          end

          # `dig` returns nil here; a non-`dig` lookup such as `start['goal']`
          # would raise NoMethodError and 500 the checkpoint-create request.
          it 'does not raise and does not update the workflows goal', :aggregate_failures do
            original_goal = workflow.goal

            expect { execute }.not_to raise_error
            expect(workflow.reload.goal).to eq(original_goal)
          end
        end

        context 'when the goal is only at __start__.context.goal (pre-created CLI workflow)' do
          let(:checkpoint) do
            {
              "channel_values" => {
                "__start__" => {
                  "status" => "Not Started",
                  "context" => { "goal" => "What was the last commit?" }
                }
              }
            }
          end

          it 'backfills the goal from the nested context goal' do
            expect { execute }.to change { workflow.reload.goal }.to('What was the last commit?')
          end
        end

        context 'when __start__.goal is blank and the goal is at __start__.context.goal' do
          let(:checkpoint) do
            {
              "channel_values" => {
                "__start__" => {
                  "goal" => "",
                  "context" => { "goal" => "What was the last commit?" }
                }
              }
            }
          end

          it 'backfills the goal from the nested context goal' do
            expect { execute }.to change { workflow.reload.goal }.to('What was the last commit?')
          end
        end

        context 'when goal exceeds the maximum length' do
          let(:goal) { 'a' * (Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH + 1) }

          it 'truncates the goal to the maximum length without raising', :aggregate_failures do
            expect { execute }.not_to raise_error
            expect(workflow.reload.goal.length).to eq(Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH)
          end
        end

        context 'when a multibyte goal is within the character limit but over the byte limit' do
          # 4 bytes per character, so the character cut alone leaves it over GOAL_MAX_BYTESIZE.
          let(:goal) { "\u{1F98A}" * Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH }

          it 'truncates the goal to the maximum bytesize without raising', :aggregate_failures do
            expect { execute }.not_to raise_error

            saved_goal = workflow.reload.goal
            expect(saved_goal.bytesize).to be <= Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE
            expect(saved_goal).to eq("\u{1F98A}" * (Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE / 4))
          end
        end

        context 'when the goal transitions from blank to present' do
          before do
            workflow.update_columns(goal: '')
          end

          it 're-enqueues GenerateWorkflowTitleWorker so a title is generated' do
            expect(Ai::DuoWorkflows::GenerateWorkflowTitleWorker).to receive(:perform_async).with(workflow.id)

            execute
          end
        end

        context 'when the workflow was triggered by the system' do
          let(:workflow) { create(:duo_workflows_workflow, project: project, trigger_source: :system, goal: '') }

          it 'does not enqueue GenerateWorkflowTitleWorker' do
            expect(Ai::DuoWorkflows::GenerateWorkflowTitleWorker).not_to receive(:perform_async)

            execute
          end
        end

        context 'when the workflow already had a goal' do
          before do
            workflow.update_columns(goal: 'An earlier goal')
          end

          it 'does not re-enqueue GenerateWorkflowTitleWorker' do
            expect(Ai::DuoWorkflows::GenerateWorkflowTitleWorker).not_to receive(:perform_async)

            execute
          end
        end

        context 'when the goal stays blank' do
          let(:goal) { '' }

          before do
            workflow.update_columns(goal: '')
          end

          it 'does not re-enqueue GenerateWorkflowTitleWorker' do
            expect(Ai::DuoWorkflows::GenerateWorkflowTitleWorker).not_to receive(:perform_async)

            execute
          end
        end
      end

      context 'when not first checkpoint' do
        let!(:existing_checkpoint) do
          create(:duo_workflows_checkpoint, workflow: workflow)
        end

        it 'does not update the workflows goal' do
          expect { execute }.to not_change { workflow.reload.goal }
        end
      end

      it 'detects the first checkpoint without a MIN(id) aggregate scan', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new { execute }

        expect(recorder.log).not_to include(a_string_matching(/MIN\(/i))
        expect(recorder.log).to include(a_string_matching(/SELECT 1 .*p_duo_workflows_checkpoints.*LIMIT 1/im))
      end
    end

    describe 'persisting model metadata' do
      context 'when model_metadata_json is present' do
        let(:model_metadata) { '{"model":"claude-3"}' }
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, model_metadata_json: model_metadata }
        end

        it 'persists model_metadata_json on the workflow' do
          execute
          expect(workflow.reload.model_metadata_json).to eq(model_metadata)
        end

        it 'does not pass model_metadata_json to the checkpoint' do
          execute
          expect(execute[:checkpoint].reload.attributes).not_to have_key('model_metadata_json')
        end
      end

      context 'when not the first checkpoint' do
        let(:model_metadata) { '{"model":"claude-3"}' }
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, model_metadata_json: model_metadata }
        end

        let!(:existing_checkpoint) { create(:duo_workflows_checkpoint, workflow: workflow) }

        before do
          workflow.update_columns(model_metadata_json: stored_metadata)
        end

        context 'when the model changed mid-session' do
          let(:stored_metadata) { '{"model":"fable-5-1"}' }

          it 'overwrites the model metadata the earlier checkpoint recorded' do
            expect { execute }.to change { workflow.reload.model_metadata_json }.to(model_metadata)
          end

          it 'does not regenerate the title' do
            expect(Ai::DuoWorkflows::GenerateWorkflowTitleWorker).not_to receive(:perform_async)

            execute
          end
        end

        context 'when the model is unchanged' do
          let(:stored_metadata) { model_metadata }

          it 'does not write the workflow row' do
            expect(workflow).not_to receive(:update!)

            execute
          end
        end
      end

      context 'when model_metadata_json is blank' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, model_metadata_json: '' }
        end

        it 'does not update model_metadata_json on the workflow' do
          expect { execute }.to not_change { workflow.reload.model_metadata_json }
        end
      end

      context 'when model_metadata_json is not provided' do
        it 'does not update model_metadata_json on the workflow' do
          expect { execute }.to not_change { workflow.reload.model_metadata_json }
        end
      end
    end

    describe 'persisting flow metadata' do
      context 'when flow_metadata_json is present' do
        let(:flow_metadata) { '{"flow_id":"software_development","flow_version":"1.0.0"}' }
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, flow_metadata_json: flow_metadata }
        end

        it 'persists flow_metadata_json on the workflow' do
          execute
          expect(workflow.reload.flow_metadata_json).to eq(flow_metadata)
        end

        it 'does not pass flow_metadata_json to the checkpoint' do
          execute
          expect(execute[:checkpoint].reload.attributes).not_to have_key('flow_metadata_json')
        end

        context 'when the report carries keys other than the flow identity' do
          let(:flow_metadata) do
            { flow_id: 'bl_security', flow_version: '1.0.0', flow_version_constraint: '1.0.0',
              run_flow_version: '1.0.0' }.to_json
          end

          it 'keeps only the identity keys, so the session gets no trusted flow claims', :aggregate_failures do
            execute

            stored = workflow.reload.flow_metadata_json
            expect(::Gitlab::Json::SafeParser.parse(stored)).to eq('flow_id' => 'bl_security',
              'flow_version' => '1.0.0')
            expect(::Ai::DuoWorkflows::FlowMetadata.run_claims(stored)).to eq({})
          end
        end
      end

      context 'when flow_metadata_json is blank' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, flow_metadata_json: '' }
        end

        it 'does not update flow_metadata_json on the workflow' do
          expect { execute }.to not_change { workflow.reload.flow_metadata_json }
        end
      end

      context 'when flow_metadata_json is not provided' do
        it 'does not update flow_metadata_json on the workflow' do
          expect { execute }.to not_change { workflow.reload.flow_metadata_json }
        end
      end

      context 'when Rails recorded the flow the session started with' do
        let(:started) do
          { flow_id: 'developer', schema_version: 'v1', flow_version: '^4.0.0', flow_version_constraint: '^4.0.0' }
        end

        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' },
            metadata: metadata, flow_metadata_json: reported.to_json }
        end

        before do
          workflow.update!(flow_metadata_json: started.to_json)
        end

        context 'when the reported version fits the recorded constraint' do
          let(:reported) { { flow_id: 'developer', schema_version: 'v1', flow_version: '4.0.0' } }

          it 'narrows the recorded version' do
            execute

            expect(::Gitlab::Json::SafeParser.parse(workflow.reload.flow_metadata_json))
              .to eq(started.merge(flow_version: '4.0.0').stringify_keys)
          end
        end

        context 'when the reported version does not fit' do
          let(:reported) { { flow_id: 'developer', schema_version: 'v1', flow_version: '9.0.0-dev' } }

          it 'keeps the recorded flow' do
            expect { execute }.to not_change { workflow.reload.flow_metadata_json }
          end
        end
      end
    end

    context 'with channel_blobs and incremental checkpoints enabled on the workflow' do
      let_it_be_with_refind(:workflow) do
        create(:duo_workflows_workflow, incremental_checkpoints_enabled: true, project: project)
      end

      let(:channel_blobs) do
        [
          { channel: 'messages', version: '1', write_type: 'msgpack',
            step_action: 'conversation', data: Base64.strict_encode64('blob1') },
          { channel: 'search', version: '1', write_type: 'msgpack',
            step_action: 'compaction', data: Base64.strict_encode64('blob2') }
        ]
      end

      let(:params) do
        { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' }, metadata: metadata,
          channel_blobs: channel_blobs, current_thread: 2 }
      end

      it 'creates the header and blobs atomically' do
        expect { execute }.to change { workflow.reload.checkpoint_headers.count }.by(1)
          .and change { workflow.reload.checkpoint_blobs.count }.by(2)

        expect(workflow.checkpoint_headers.order(:id).last.current_thread).to eq(2)

        blobs = workflow.checkpoint_blobs.order(:id)
        expect(blobs.map(&:channel)).to eq(%w[messages search])
        expect(blobs.map(&:thread_ts).uniq).to eq([thread_ts])
        expect(blobs.map(&:step_action)).to eq(%w[conversation compaction])
        expect(blobs.map(&:current_thread).uniq).to eq([2])
        # `data` is base64-decoded to raw bytes before it hits the bytea column.
        expect(blobs.map(&:data)).to eq(%w[blob1 blob2])
      end

      context 'when the workflow is also updated in the same request' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { key: 'value' }, metadata: metadata,
            channel_blobs: channel_blobs, current_thread: 2, model_metadata_json: '{"model":"claude-3"}' }
        end

        # Regression: blobs were built on the `@workflow.checkpoint_blobs`
        # association and persisted with `bulk_insert!`, which leaves them
        # unpersisted in memory. The subsequent `@workflow.update!` (here from
        # model metadata) autosaved the association and inserted every blob a
        # second time.
        it 'writes each blob exactly once' do
          expect { execute }.to change { workflow.reload.checkpoint_blobs.count }.by(channel_blobs.size)

          written = workflow.checkpoint_blobs.pluck(:channel, :version)
          expect(written).to match_array(written.uniq)
        end
      end

      it 'anchors blob workflow_created_at to the workflow created_at (partition key), keeping created_at honest' do
        workflow.update!(created_at: 3.days.ago)

        execute

        blobs = workflow.checkpoint_blobs
        # Partition key mirrors the workflow's created_at (compared at DB precision).
        expect(blobs.map(&:workflow_created_at).uniq).to eq([workflow.reload.created_at])
        # created_at is the real write time, not the workflow's (3-days-ago) created_at.
        expect(blobs.map(&:created_at)).to all(be_within(1.minute).of(Time.current))
      end

      it 'skips duplicate blobs when the same delta is re-sent' do
        # A redundant re-send repeats the same thread_ts, so blobs collide on the
        # unique index and are skipped; only the header (not deduped) doubles.
        described_class.new(workflow: workflow, params: params).execute
        expect(workflow.reload.checkpoint_blobs.count).to eq(2)

        expect { described_class.new(workflow: workflow, params: params).execute }
          .to not_change { workflow.reload.checkpoint_blobs.count }
      end

      context 'when a re-send carries a compaction for an already-stored version' do
        let(:resend_blobs) do
          [
            # Same (channel, version) as the first send but step_action=compaction:
            # a force_rewrite re-emits the full value, and it must NOT be deduped.
            { channel: 'messages', version: '1', write_type: 'msgpack',
              step_action: 'compaction', data: Base64.strict_encode64('blob1-full') }
          ]
        end

        it 'stores it alongside the conversation delta' do
          execute

          resend = params.merge(channel_blobs: resend_blobs)
          expect { described_class.new(workflow: workflow, params: resend).execute }
            .to change { workflow.reload.checkpoint_blobs.count }.by(1)

          messages = workflow.checkpoint_blobs.where(channel: 'messages', version: '1')
          expect(messages.map(&:step_action)).to match_array(%w[conversation compaction])
        end
      end

      context 'when a blob fails to decode after the header is written' do
        let(:channel_blobs) do
          [{ channel: 'messages', version: '1', write_type: 'msgpack',
             step_action: 'conversation', data: 'not base64' }]
        end

        it 'rolls back the header and the blobs together', :aggregate_failures do
          result = nil

          expect { result = execute }
            .to not_change { workflow.reload.checkpoint_headers.count }
            .and not_change { workflow.checkpoint_blobs.count }
          expect(result[:status]).to eq(:error)
        end
      end
    end

    context 'with incremental checkpoints enabled on the workflow' do
      let_it_be_with_refind(:workflow) do
        create(:duo_workflows_workflow, incremental_checkpoints_enabled: true, project: project)
      end

      let(:checkpoint) do
        { 'v' => 1, 'channel_versions' => { 'messages' => '1' },
          'channel_values' => { 'messages' => %w[a b], 'ui_chat_log' => [{ 'x' => 1 }] } }
      end

      let(:params) do
        { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata, current_thread: 2 }
      end

      it 'writes a slim header with channel_values stripped' do
        expect { execute }.to change { workflow.reload.checkpoint_headers.count }.by(1)

        written = workflow.checkpoint_headers.order(:id).last
        expect(written.thread_ts).to eq(thread_ts)
        expect(written.parent_ts).to eq(parent_ts)
        expect(written.current_thread).to eq(2)
        expect(written.metadata).to eq(metadata.stringify_keys)
        # channel_values lives in the blobs; the header keeps only the rest.
        expect(written.checkpoint).to eq({ 'v' => 1, 'channel_versions' => { 'messages' => '1' } })
      end

      it 'records the live channel membership' do
        execute

        expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages ui_chat_log])
      end

      context 'when a channel has a version but no value (consumed since the last checkpoint)' do
        let(:checkpoint) do
          { 'v' => 1, 'channel_versions' => { 'messages' => '1', 'branch:to:agent' => '2' },
            'channel_values' => { 'messages' => %w[a b] } }
        end

        # channel_versions keeps consumed channels, so it cannot stand in for membership.
        it 'records only the channels that still have a value' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages])
        end
      end

      context 'when the checkpoint has no channel_values' do
        let(:checkpoint) { { 'v' => 1, 'channel_versions' => {} } }

        it 'writes no membership, which the read path reads as "not recorded"' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to be_nil
        end
      end

      context 'when channel_values is empty' do
        let(:checkpoint) { { 'v' => 1, 'channel_values' => {} } }

        it 'writes an empty membership, distinct from "not recorded"' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq([])
        end
      end

      context 'when channel_values is not a hash' do
        let(:checkpoint) { { 'v' => 1, 'channel_values' => %w[messages] } }

        it 'writes no membership instead of raising' do
          expect { execute }.to change { workflow.reload.checkpoint_headers.count }.by(1)

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to be_nil
        end
      end

      # The endpoint caps the param, so only the derived list can exceed the column's
      # check constraint. A raw PG::CheckViolation would reach the caller otherwise.
      context 'when channel_values has more channels than the header can record' do
        let(:limit) { Ai::DuoWorkflows::CheckpointHeader::CHANNEL_KEYS_LIMIT }
        let(:checkpoint) do
          { 'v' => 1, 'channel_values' => (0..limit).to_h { |i| ["chan#{i}", "v#{i}"] } }
        end

        it 'returns a legible error and writes nothing' do
          result = nil

          expect { result = execute }.to not_change { workflow.reload.checkpoint_headers.count }

          expect(result[:status]).to eq(:error)
          expect(result[:message]).to eq(
            "channel_values has #{limit + 1} channels, more than the #{limit} a checkpoint header can record"
          )
        end

        it 'accepts exactly the limit' do
          at_limit = { 'v' => 1, 'channel_values' => (1..limit).to_h { |i| ["chan#{i}", "v#{i}"] } }
          result = described_class.new(workflow: workflow, params: params.merge(checkpoint: at_limit)).execute

          expect(result[:status]).to eq(:success)
          expect(workflow.checkpoint_headers.order(:id).last.channel_keys.size).to eq(limit)
        end

        # The param path is already capped, and it wins, so the derived list is not read.
        it 'is not reached when the param is given' do
          result = described_class.new(
            workflow: workflow, params: params.merge(channel_keys: %w[messages])
          ).execute

          expect(result[:status]).to eq(:success)
          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages])
        end
      end

      context 'with a channel_keys param' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata,
            current_thread: 2, channel_keys: %w[messages] }
        end

        # The gateway knows the live membership; channel_values is only a stand-in.
        it 'records the param, not the channel_values keys' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages])
        end

        context 'when the param is an empty array' do
          let(:params) { super().merge(channel_keys: []) }

          it 'records an empty membership, distinct from "not recorded"' do
            execute

            expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq([])
          end
        end

        context 'when the param is not an array' do
          let(:params) { super().merge(channel_keys: 'messages') }

          it 'falls back to the channel_values keys instead of raising' do
            expect { execute }.to change { workflow.reload.checkpoint_headers.count }.by(1)

            expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages ui_chat_log])
          end
        end
      end

      context 'with a checkpoint_ns' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata,
            current_thread: 2, checkpoint_ns: 'research_agent:0f8ba4c5' }
        end

        it 'copies the langgraph namespace onto the header' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.checkpoint_ns).to eq('research_agent:0f8ba4c5')
        end
      end

      context 'with a blank checkpoint_ns' do
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata,
            current_thread: 2, checkpoint_ns: '' }
        end

        it 'writes nil, matching the normalization the checkpoint applies' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.checkpoint_ns).to be_nil
        end
      end

      it 'anchors header workflow_created_at to the workflow created_at, keeping created_at honest' do
        workflow.update!(created_at: 3.days.ago)

        execute

        header = workflow.checkpoint_headers.order(:id).last
        expect(header.workflow_created_at).to eq(workflow.reload.created_at)
        expect(header.created_at).to be_within(1.minute).of(Time.current)
      end

      context 'when the checkpoint is only channel_values (slim header is empty)' do
        let(:checkpoint) { { 'channel_values' => { '__start__' => { 'goal' => 'g' } } } }

        it 'still writes an (empty) header' do
          expect { execute }.to change { workflow.reload.checkpoint_headers.count }.by(1)

          expect(execute[:status]).to eq(:success)
          expect(workflow.checkpoint_headers.order(:id).last.checkpoint).to eq({})
        end
      end

      it 'appends another header when the same checkpoint is re-sent (no dedup)' do
        execute
        expect(workflow.reload.checkpoint_headers.count).to eq(1)

        # Append-only, like p_duo_workflows_checkpoints; readers take the latest.
        expect { described_class.new(workflow: workflow, params: params).execute }
          .to change { workflow.reload.checkpoint_headers.count }.by(1)
      end

      context 'when a header already exists but the full row was pruned (30-day TTL)' do
        let(:checkpoint) { { 'channel_values' => { '__start__' => { 'goal' => 'A new goal' } } } }
        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata }
        end

        before do
          create(:duo_workflows_checkpoint_header, workflow: workflow)
        end

        # First-run detection reads headers, not the full table, so an aged-out
        # full row does not make this look like the first checkpoint again.
        it 'is not treated as the first checkpoint and does not re-backfill the goal' do
          expect { execute }.to not_change { workflow.reload.goal }
        end
      end
    end

    context 'with incremental checkpoints enabled, channel_values and channel_blobs' do
      let_it_be_with_refind(:workflow) do
        create(:duo_workflows_workflow, incremental_checkpoints_enabled: true, project: project)
      end

      let(:checkpoint) do
        { 'v' => 1, 'channel_versions' => { 'messages' => '1' },
          'channel_values' => { 'messages' => %w[a b] } }
      end

      let(:channel_blobs) do
        [{ channel: 'messages', version: '1', write_type: 'json',
           step_action: 'conversation', data: Base64.strict_encode64('blob') }]
      end

      let(:params) do
        { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: checkpoint, metadata: metadata,
          channel_blobs: channel_blobs, current_thread: 2 }
      end

      it 'writes only the header and blobs, not the full checkpoint row' do
        expect { execute }
          .to change { workflow.reload.checkpoint_headers.count }.by(1)
          .and change { workflow.reload.checkpoint_blobs.count }.by(1)
          .and not_change { workflow.reload.checkpoints.count }
      end

      # The shape the gateway sends in this mode: the skeleton drops channel_values,
      # so the param is the only source of the membership.
      context 'when the checkpoint has no channel_values and channel_keys is given' do
        let(:checkpoint) { { 'v' => 1, 'channel_versions' => { 'messages' => '1' } } }
        let(:params) { super().merge(channel_keys: %w[messages ui_chat_log]) }

        it 'records the param on the header' do
          execute

          expect(workflow.checkpoint_headers.order(:id).last.channel_keys).to eq(%w[messages ui_chat_log])
        end
      end

      it 'returns success with the (unpersisted) checkpoint' do
        result = execute

        expect(result[:status]).to eq(:success)
        expect(result[:checkpoint]).to be_a(Ai::DuoWorkflows::Checkpoint)
        expect(result[:checkpoint]).not_to be_persisted
      end

      it 'publishes the header just written instead of the unsaved checkpoint' do
        execute

        expect(GraphqlTriggers).to have_received(:workflow_events_updated).with(
          an_instance_of(Ai::DuoWorkflows::CheckpointHeader).and(having_attributes(thread_ts: thread_ts))
        )
      end

      context 'when the checkpoint belongs to a nested lineage' do
        let(:params) { super().merge(checkpoint_ns: 'delegation:1') }

        before do
          create(:duo_workflows_checkpoint_header, workflow: workflow)
        end

        it 'publishes the header of that lineage, not the newest top-level one' do
          execute

          expect(GraphqlTriggers).to have_received(:workflow_events_updated).with(
            having_attributes(checkpoint_ns: 'delegation:1', thread_ts: thread_ts)
          )
        end
      end

      it 'publishes the second header when the same workflow instance writes twice' do
        published = []
        allow(GraphqlTriggers).to receive(:workflow_events_updated) { |event| published << event }
        first_ts, second_ts = Array.new(2) { Gitlab::Utils.uuid_v7 }.sort

        described_class.new(workflow: workflow, params: params.merge(thread_ts: first_ts)).execute
        described_class.new(workflow: workflow, params: params.merge(thread_ts: second_ts, parent_ts: first_ts)).execute

        expect(published.map(&:thread_ts)).to eq([first_ts, second_ts])
      end

      it 'still succeeds when publishing the checkpoint fails' do
        allow(GraphqlTriggers).to receive(:workflow_events_updated).and_raise(ActiveRecord::QueryCanceled)

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(ActiveRecord::QueryCanceled), workflow_id: workflow.id)

        expect(execute[:status]).to eq(:success)
        expect(workflow.reload.checkpoint_headers.count).to eq(1)
      end

      # The file-wide stub never serializes the payload, so it hid a Global ID error
      # for the unsaved checkpoint: https://gitlab.com/gitlab-com/gl-infra/production/-/issues/23280
      it 'serializes the published header for the GraphQL subscription' do
        allow(GraphqlTriggers).to receive(:workflow_events_updated).and_call_original
        expect(GraphQL::Subscriptions::Serialize).to receive(:dump).and_call_original
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        expect(execute[:status]).to eq(:success)
      end

      it 'writes the workflow row once when the first checkpoint persists attributes' do
        allow_next_instance_of(described_class) do |service|
          allow(service).to receive(:persist_workflow_updates).and_return(true)
        end

        expect(workflow).not_to receive(:touch)

        expect(execute[:status]).to eq(:success)
      end

      it 'still succeeds when touching the workflow fails' do
        allow(workflow).to receive(:touch).and_raise(ActiveRecord::LockWaitTimeout)

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(ActiveRecord::LockWaitTimeout), workflow_id: workflow.id)

        expect(execute[:status]).to eq(:success)
        expect(workflow.reload.checkpoint_headers.count).to eq(1)
      end

      it 'touches the workflow so CleanStuckWorkflowsService does not fail it' do
        workflow.update_column(:updated_at, 2.hours.ago)

        expect { execute }.to change { workflow.reload.updated_at }

        expect(Ai::DuoWorkflows::Workflow.stale_since(
          Ai::DuoWorkflows::CleanStuckWorkflowsService::EXPIRATION_IN_MINUTES.minutes.ago
        )).not_to include(workflow)
      end

      context 'when the checkpoint payload is invalid' do
        let(:thread_ts) { '' }

        it 'writes nothing and returns an error', :aggregate_failures do
          result = nil

          expect { result = execute }
            .to not_change { Ai::DuoWorkflows::CheckpointHeader.count }
            .and not_change { Ai::DuoWorkflows::CheckpointBlob.count }
          expect(result[:status]).to eq(:error)
          expect(result[:message].to_s).to include("can't be blank")
        end
      end

      context 'when it is the first checkpoint' do
        let(:checkpoint) do
          { 'channel_values' => { '__start__' => { 'goal' => 'Hello, World!' } } }
        end

        it 'backfills the workflow goal from the header (no full row exists)' do
          expect { execute }.to change { workflow.reload.goal }.to('Hello, World!')
        end

        # Regression: the checkpoint was built on the `@workflow.checkpoints`
        # association, so the goal backfill's `@workflow.update!` autosaved it and
        # wrote the legacy row that incremental-only exists to skip.
        it 'still writes no full checkpoint row' do
          expect { execute }.to not_change { workflow.reload.checkpoints.count }
        end
      end

      context 'when it is not the first checkpoint' do
        let(:checkpoint) do
          { 'channel_values' => { '__start__' => { 'goal' => 'A new goal' } } }
        end

        before do
          create(:duo_workflows_checkpoint_header, workflow: workflow)
        end

        # first_checkpoint? reads the header table (no full row exists here), so
        # an existing header marks this as not-first and the goal is kept.
        it 'does not re-backfill the workflow goal' do
          expect { execute }.to not_change { workflow.reload.goal }
        end
      end

      # The gateway drops channel_values from the payload once Rails advertises
      # incremental_checkpoints_only, so the checkpoint is the skeleton and the blobs carry the state.
      context 'when the payload carries no channel_values' do
        let(:checkpoint) do
          { 'v' => 3, 'ts' => '2026-08-13T10:00:00Z', 'id' => thread_ts,
            'channel_versions' => { '__start__' => '1' }, 'versions_seen' => {}, 'updated_channels' => nil }
        end

        let(:start_blob_data) { Zlib::Deflate.deflate({ 'goal' => 'Fix the flaky spec' }.to_json) }
        let(:channel_blobs) do
          [{ channel: '__start__', version: '1', write_type: 'json',
             step_action: 'compaction', data: Base64.strict_encode64(start_blob_data) }]
        end

        it 'writes the whole skeleton to the header, plus the blobs', :aggregate_failures do
          expect { execute }
            .to change { workflow.reload.checkpoint_headers.count }.by(1)
            .and change { workflow.reload.checkpoint_blobs.count }.by(1)
            .and not_change { workflow.reload.checkpoints.count }

          expect(execute[:status]).to eq(:success)
          expect(workflow.checkpoint_headers.order(:id).last.checkpoint).to eq(checkpoint)
        end

        it 'backfills the workflow goal from the __start__ blob' do
          expect { execute }.to change { workflow.reload.goal }.to('Fix the flaky spec')
        end

        context 'when the goal is nested under context (pre-created CLI workflow)' do
          let(:start_blob_data) do
            Zlib::Deflate.deflate({ 'context' => { 'goal' => 'What was the last commit?' } }.to_json)
          end

          it 'backfills the goal from the nested context goal' do
            expect { execute }.to change { workflow.reload.goal }.to('What was the last commit?')
          end
        end

        context 'when the __start__ blob is not decodable' do
          let(:start_blob_data) { 'not zlib' }

          it 'writes the checkpoint and leaves the goal alone', :aggregate_failures do
            expect(::Gitlab::ErrorTracking).to receive(:track_exception)
              .with(instance_of(::Gitlab::DuoWorkflow::ChannelValuesReconstructor::CorruptBlobError),
                workflow_id: workflow.id)

            result = nil
            expect { result = execute }
              .to change { workflow.reload.checkpoint_blobs.count }.by(1)
              .and not_change { workflow.reload.goal }
            expect(result[:status]).to eq(:success)
          end
        end

        # The backfill runs after the header and blobs commit, so no decode failure,
        # whatever its class, may turn an already-written checkpoint into an error.
        context 'when decoding the __start__ blob fails unexpectedly' do
          before do
            allow(::Gitlab::DuoWorkflow::ChannelValuesReconstructor)
              .to receive(:decode).and_raise(TypeError, 'no implicit conversion')
          end

          it 'writes the checkpoint and leaves the goal alone', :aggregate_failures do
            expect(::Gitlab::ErrorTracking).to receive(:track_exception)
              .with(instance_of(TypeError), workflow_id: workflow.id)

            result = nil
            expect { result = execute }
              .to change { workflow.reload.checkpoint_blobs.count }.by(1)
              .and not_change { workflow.reload.goal }
            expect(result[:status]).to eq(:success)
          end
        end

        context 'when no blob carries __start__' do
          let(:channel_blobs) do
            [{ channel: 'ui_chat_log', version: '1', write_type: 'json', step_action: 'conversation',
               data: Base64.strict_encode64(Zlib::Deflate.deflate([{ 'content' => 'hi' }].to_json)) }]
          end

          it 'leaves the goal alone' do
            expect { execute }.to not_change { workflow.reload.goal }
          end
        end
      end
    end

    context 'with incremental checkpoints disabled on the workflow' do
      let_it_be_with_refind(:workflow) do
        create(:duo_workflows_workflow, incremental_checkpoints_enabled: false, project: project)
      end

      it 'does not write a header' do
        expect { execute }.to not_change { Ai::DuoWorkflows::CheckpointHeader.count }
      end
    end

    context 'with channel_blobs and incremental checkpoints disabled on the workflow' do
      let_it_be_with_refind(:workflow) do
        create(:duo_workflows_workflow, incremental_checkpoints_enabled: false, project: project)
      end

      let(:channel_blobs) do
        [{ channel: 'messages', version: '1', write_type: 'msgpack',
           step_action: 'conversation', data: Base64.strict_encode64('blob') }]
      end

      it 'ignores channel_blobs and creates the checkpoint only' do
        expect { execute }.to change { workflow.reload.checkpoints.count }.by(1)
          .and not_change { Ai::DuoWorkflows::CheckpointBlob.count }
      end

      context 'when the payload carries no channel_values' do
        let(:channel_blobs) do
          [{ channel: '__start__', version: '1', write_type: 'json', step_action: 'compaction',
             data: Base64.strict_encode64(Zlib::Deflate.deflate({ 'goal' => 'From a blob' }.to_json)) }]
        end

        let(:params) do
          { thread_ts: thread_ts, parent_ts: parent_ts, checkpoint: { 'id' => thread_ts },
            metadata: metadata, channel_blobs: channel_blobs }
        end

        # These blobs are never stored, so the goal must not come from them.
        it 'does not read the goal from the blobs' do
          expect { execute }.to not_change { workflow.reload.goal }
        end
      end
    end
  end
end
