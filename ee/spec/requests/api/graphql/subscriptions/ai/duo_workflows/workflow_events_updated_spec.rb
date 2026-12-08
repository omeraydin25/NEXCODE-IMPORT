# frozen_string_literal: true

require "spec_helper"

RSpec.describe 'Subscriptions::Ai::DuoWorkflows::WorkflowEventsUpdated', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:user) { create(:user) }
  let(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let(:checkpoint) { create(:duo_workflows_checkpoint, :ui_chat_log, project: project, workflow: workflow) }
  let(:subscription_query) do
    <<~SUBSCRIPTION
      subscription {
        workflowEventsUpdated(workflowId: \"#{workflow.to_gid}\") {
          checkpoint
          metadata
          errors
          threadTs
          workflowStatus
          executionStatus
          duoMessages {
            content
            messageType
            status
            toolInfo
            timestamp
            correlationId
            role
          }
        }
      }
    SUBSCRIPTION
  end

  let(:subscribe) do
    mock_channel = Graphql::Subscriptions::ActionCable::MockActionCable.get_mock_channel
    GitlabSchema.execute(subscription_query, context: { current_user: user, channel: mock_channel })
    mock_channel
  end

  let(:updated_workflow) { graphql_dig_at(graphql_data(response[:result]), :workflowEventsUpdated) }

  before do
    stub_const('GitlabSchema', Graphql::Subscriptions::ActionCable::MockGitlabSchema)
    Graphql::Subscriptions::ActionCable::MockActionCable.clear_mocks
  end

  subject(:response) do
    subscription_response do
      GraphqlTriggers.workflow_events_updated(checkpoint)
    end
  end

  context 'when duo workflow is not available' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(false)
    end

    it 'does not receive any data' do
      expect(response).to be_nil
    end
  end

  context "when duo workflow is available" do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
      end
    end

    context 'when user is unauthorized' do
      before_all do
        project.add_guest(user)
      end

      it 'does not receive any data' do
        expect(response).to be_nil
      end
    end

    context 'when user is a compliance reviewer with :read_agent_artifacts but not the workflow owner' do
      let_it_be(:reviewer) { create(:user) }
      let_it_be(:reviewer_role) do
        create(:member_role, :guest, :read_agent_artifacts, namespace: group)
      end

      let_it_be(:reviewer_membership) do
        create(:group_member, :guest, member_role: reviewer_role, user: reviewer, group: group)
      end

      let(:subscription_query) do
        <<~SUBSCRIPTION
          subscription {
            workflowEventsUpdated(workflowId: \"#{workflow.to_gid}\") {
              checkpoint
            }
          }
        SUBSCRIPTION
      end

      let(:subscribe) do
        mock_channel = Graphql::Subscriptions::ActionCable::MockActionCable.get_mock_channel
        GitlabSchema.execute(subscription_query, context: { current_user: reviewer, channel: mock_channel })
        mock_channel
      end

      before do
        stub_licensed_features(
          custom_roles: true,
          project_level_compliance_dashboard: true,
          group_level_compliance_dashboard: true
        )
      end

      it 'does not receive any data' do
        expect(response).to be_nil
      end
    end

    context 'when user is authorized' do
      let_it_be(:chat_log) do
        [{ "content" => "hi", "correlationId" => nil, "messageType" => "user", "role" => nil, "status" => "success",
           "timestamp" => "2025-11-25T21:10:57.734182+00:00", "toolInfo" => "null" }]
      end

      before_all do
        project.add_developer(user)
      end

      it 'receives updated workflow_event data' do
        # Reload to compare against jsonb-normalized values: Postgres
        # jsonb reorders keys (by length, then alpha), so an in-memory
        # factory Hash and the API's serialized response only line up
        # after a DB round-trip.
        stored = checkpoint.reload
        expect(Gitlab::Json.safe_parse(updated_workflow['checkpoint'])).to eq(stored.checkpoint)
        expect(Gitlab::Json.safe_parse(updated_workflow['metadata'])).to eq(stored.metadata)
        expect(updated_workflow['errors']).to eq([])
        expect(updated_workflow['workflowStatus']).to eq('CREATED')
        expect(updated_workflow['executionStatus']).to eq('Created')
        expect(updated_workflow['duoMessages']).to eq(chat_log)
      end

      context 'when duo_features_enabled settings is turned off' do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        it 'does not receive any data' do
          expect(response).to be_nil
        end
      end

      context 'when the workflow is published without a checkpoint' do
        let(:workflow) { create(:duo_workflows_workflow, :finished, project: project, user: user) }

        subject(:response) do
          subscription_response do
            GraphqlTriggers.workflow_events_updated(workflow)
          end
        end

        it 'receives the workflow status on an empty event', :aggregate_failures do
          expect(updated_workflow['workflowStatus']).to eq('FINISHED')
          expect(updated_workflow['executionStatus']).to eq('Finished')
          expect(updated_workflow['checkpoint']).to be_nil
          expect(updated_workflow['duoMessages']).to eq([])
        end

        context 'when the subscriber does not own the workflow' do
          let(:workflow) { create(:duo_workflows_workflow, :finished, project: project, user: create(:user)) }

          it 'does not receive any data' do
            expect(response).to be_nil
          end
        end

        context 'when reading from blobs' do
          let(:workflow) do
            create(:duo_workflows_workflow, :finished, project: project, user: user,
              incremental_checkpoints_enabled: true)
          end

          # The empty event has no thread_ts, like the missing latest header, so it reads through the cache.
          it 'serves no messages and caches nothing', :aggregate_failures do
            expect_next_instance_of(Gitlab::DuoWorkflow::ChatHistoryCache) do |cache|
              expect(cache).to receive(:history).and_call_original
            end
            expect(Rails.cache).not_to receive(:write_multi)

            expect(updated_workflow['duoMessages']).to eq([])
          end
        end
      end

      context 'when CreateCheckpointService writes a checkpoint under incremental-only' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, incremental_checkpoints_enabled: true)
        end

        let(:ui_chat_log) do
          [{ 'status' => 'success', 'content' => 'hi', 'timestamp' => '2025-11-25T21:10:57.734182+00:00',
             'tool_info' => nil, 'message_type' => 'user', 'correlation_id' => nil }]
        end

        let(:thread_ts) { Gitlab::Utils.uuid_v7 }
        let(:params) do
          {
            thread_ts: thread_ts, parent_ts: Gitlab::Utils.uuid_v7, current_thread: 0,
            checkpoint: { 'v' => 1, 'channel_versions' => { 'ui_chat_log' => '1' } },
            metadata: { 'source' => 'loop' },
            channel_keys: %w[ui_chat_log],
            channel_blobs: [{
              channel: 'ui_chat_log', version: '1', write_type: 'json', step_action: 'conversation',
              data: Base64.strict_encode64(Zlib::Deflate.deflate(Gitlab::Json.dump(ui_chat_log)))
            }]
          }
        end

        subject(:response) do
          subscription_response do
            ::Ai::DuoWorkflows::CreateCheckpointService.new(workflow: workflow, params: params).execute
          end
        end

        it 'receives the checkpoint that was just written', :aggregate_failures do
          expect(updated_workflow['threadTs']).to eq(thread_ts)
          expect(Gitlab::Json.safe_parse(updated_workflow['metadata'])).to eq('source' => 'loop')
          expect(updated_workflow['duoMessages']).to eq(chat_log)
          expect(workflow.reload.checkpoints).to be_empty
        end
      end

      # The payload round-trips through GlobalID: ActionCableSubscriptions#execute_all
      # dumps it with to_gid_param and the subscriber reloads it with
      # GlobalID::Locator.locate. A CheckpointHeader without a to_global_id override
      # would serialize its composite primary key and come back nil.
      context 'when the event is a checkpoint header' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, incremental_checkpoints_enabled: true)
        end

        let(:checkpoint) { create(:duo_workflows_checkpoint_header, workflow: workflow) }

        it 'receives the header instead of a null payload', :aggregate_failures do
          expect(updated_workflow).to be_present
          expect(Gitlab::Json.safe_parse(updated_workflow['metadata'])).to eq(checkpoint.reload.metadata)
          expect(updated_workflow['workflowStatus']).to eq('CREATED')
        end
      end
    end
  end

  describe 'subscription cap', :clean_gitlab_redis_shared_state do
    before_all do
      project.add_developer(user)
    end

    let(:subscription_class) { Subscriptions::Ai::DuoWorkflows::WorkflowEventsUpdated }
    let(:cap_claims) { [] }
    let(:other_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
      end
      allow(subscription_class.cap_policy).to receive_messages(per_scope: 2, per_user: 3)
    end

    def execute_subscription(target = workflow, subscriber = user, claims = cap_claims)
      query = %(subscription { workflowEventsUpdated(workflowId: "#{target.to_gid}") { workflowStatus } })
      channel = Graphql::Subscriptions::ActionCable::MockActionCable.get_mock_channel

      GitlabSchema.execute(query, context: { current_user: subscriber, channel: channel, cap_claims: claims })
    end

    def error_messages(result)
      result.to_h['errors']&.pluck('message')
    end

    def live_subscriptions
      GitlabSchema.subscriptions.instance_variable_get(:@subscriptions).size
    end

    it 'accepts subscriptions up to the session cap and rejects the next one', :aggregate_failures do
      live_before = live_subscriptions

      expect(Array.new(2) { error_messages(execute_subscription) }).to eq([nil, nil])

      expect(error_messages(execute_subscription)).to eq(['Too many subscriptions'])
      expect(live_subscriptions - live_before).to eq(2)
    end

    it 'frees a slot when the claims are released' do
      2.times { execute_subscription }
      Gitlab::Graphql::Subscriptions::CapStore.release([cap_claims.first])

      expect(error_messages(execute_subscription)).to be_nil
    end

    it 'counts another spelling of the same workflow id against the same session' do
      2.times { execute_subscription }
      padded_gid = "gid://gitlab/Ai::DuoWorkflows::Workflow/0#{workflow.id}"
      query = %(subscription { workflowEventsUpdated(workflowId: "#{padded_gid}") { workflowStatus } })
      channel = Graphql::Subscriptions::ActionCable::MockActionCable.get_mock_channel

      result = GitlabSchema.execute(query, context: { current_user: user, channel: channel, cap_claims: cap_claims })

      expect(error_messages(result)).to eq(['Too many subscriptions'])
    end

    it 'does not affect another session', :aggregate_failures do
      2.times { execute_subscription }

      expect(error_messages(execute_subscription(other_workflow))).to be_nil
    end

    it 'does not affect another user', :aggregate_failures do
      other_user = create(:user)
      project.add_developer(other_user)
      workflow_of_other_user = create(:duo_workflows_workflow, project: project, user: other_user)
      2.times { execute_subscription }

      expect(error_messages(execute_subscription(workflow_of_other_user, other_user, []))).to be_nil
    end

    it 'enforces the per-user total across sessions' do
      third_workflow = create(:duo_workflows_workflow, project: project, user: user)
      2.times { execute_subscription }
      execute_subscription(other_workflow)

      expect(error_messages(execute_subscription(third_workflow))).to eq(['Too many subscriptions'])
    end

    it 'counts the rejection and the subscriptions', :aggregate_failures do
      expect(Gitlab::Graphql::Subscriptions::RejectedSubscriptions)
        .to receive(:count).with('workflowEventsUpdated', :session_cap_exceeded)
      expect(subscription_class.subscribe_counter).to receive(:increment).with(event: 'subscribe').twice

      3.times { execute_subscription }
    end

    it 'allows the subscription when Redis fails' do
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(Redis::CannotConnectError)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      expect(Array.new(4) { error_messages(execute_subscription) }).to all(be_nil)
    end
  end

  def subscription_response
    subscription_channel = subscribe
    yield
    subscription_channel.mock_broadcasted_messages.first
  end
end
