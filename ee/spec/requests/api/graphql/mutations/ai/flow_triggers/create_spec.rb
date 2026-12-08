# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::FlowTriggers::Create, :clean_gitlab_redis_rate_limiting,
  feature_category: :dap_triggers do
  include GraphqlHelpers
  include Ai::Catalog::TestHelpers

  let_it_be(:project) { create(:project, :repository, :in_group, maintainers: [service_account]) }
  let_it_be(:group_owner) { create(:user, owner_of: project.group) }
  let_it_be(:service_account) { create(:service_account, provisioned_by_group: project.root_ancestor) }
  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

  let(:current_user) { group_owner }
  let(:mutation) { graphql_mutation(:ai_flow_trigger_create, params) }
  let(:description) { 'Description' }
  let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:mention]] }
  let(:params) do
    {
      project_path: project.full_path,
      user_id: service_account.to_global_id,
      description: description,
      event_types: event_types,
      config_path: '.gitlab/duo/agents.yml'
    }
  end

  subject(:execute) { post_graphql_mutation(mutation, current_user: current_user) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    ::Ai::Setting.for_organization(current_organization).update!(duo_core_features_enabled: true)

    stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true,
      duo_features_enabled: true)
  end

  shared_examples 'an authorization failure' do
    it_behaves_like 'a mutation that returns a top-level access error'

    it 'does not create a flow trigger' do
      expect { execute }.not_to change { Ai::FlowTrigger.count }
    end
  end

  context 'when user does not have permission' do
    let(:current_user) { create(:user).tap { |user| project.add_developer(user) } }

    it_behaves_like 'an authorization failure'
  end

  context 'when graphql params are invalid' do
    let(:description) { nil }

    it 'returns the validation error' do
      execute

      expect(graphql_errors.first['message']).to include('description (Expected value to not be null)')
    end
  end

  context 'when the service refuses the change' do
    let(:mutation) { graphql_mutation(:ai_flow_trigger_create, params, 'errors errorReason') }

    where(:reason, :error_reason) do
      [
        [::Ai::FlowTriggers::BaseService::ERROR_REASON_INSUFFICIENT_SERVICE_ACCOUNT_ACCESS,
          'INSUFFICIENT_SERVICE_ACCOUNT_ACCESS'],
        [::Ai::FlowTriggers::BaseService::ERROR_REASON_UNAUTHORIZED, nil]
      ]
    end

    with_them do
      before do
        allow_next_instance_of(::Ai::FlowTriggers::CreateService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'refused', reason: reason))
        end
      end

      it 'returns the error and the reason the frontend can match' do
        execute

        expect(graphql_data_at(:ai_flow_trigger_create)).to eq('errors' => ['refused'], 'errorReason' => error_reason)
      end
    end
  end

  context 'when model params are invalid' do
    let(:description) { 'a' * 256 }

    it 'returns the validation error' do
      execute

      expect(graphql_data_at(:ai_flow_trigger_create, :errors).first).to include(
        'Description is too long (maximum is 255 characters)'
      )
      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger)).to be_nil
    end
  end

  it 'creates a flow trigger with expected data' do
    execute

    trigger = Ai::FlowTrigger.last
    expect(trigger).to have_attributes(
      description: description,
      user_id: service_account.id,
      project_id: project.id,
      event_types: event_types,
      config_path: '.gitlab/duo/agents.yml',
      active: true
    )
  end

  context 'when active is set to false' do
    let(:params) { super().merge(active: false) }

    it 'creates an inactive flow trigger' do
      execute

      expect(Ai::FlowTrigger.last.active).to be(false)
      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger, :active)).to be(false)
    end
  end

  it 'returns the new trigger' do
    execute

    expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger)).to match a_hash_including(
      'description' => description,
      'eventTypes' => event_types,
      'configPath' => '.gitlab/duo/agents.yml',
      'configUrl' => "/#{project.full_path}/-/blob/#{project.default_branch}/.gitlab/duo/agents.yml",
      'project' => a_hash_including('id' => project.to_global_id.to_s),
      'user' => a_hash_including('id' => service_account.to_global_id.to_s)
    )
  end

  context 'with granular token permissions' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_ai_flow_trigger do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:authz_mutation) { graphql_mutation(:ai_flow_trigger_create, params, 'errors') }
      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end
  end

  context 'when filter is provided' do
    # Build the query by hand and pass the variables as a raw JSON string so that
    # `prepare_variables` does not camelize keys inside the JSON-typed `filter`
    # argument (a test-helper artifact that does not reflect real client behavior).
    let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]] }

    let(:filter) do
      {
        'pipeline_hooks' => {
          'match' => 'all',
          'rules' => [
            { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' }
          ]
        }
      }
    end

    let(:query) do
      <<~MUTATION
        mutation($input: AiFlowTriggerCreateInput!) {
          aiFlowTriggerCreate(input: $input) {
            aiFlowTrigger { id filter }
            errors
          }
        }
      MUTATION
    end

    let(:input) do
      {
        projectPath: project.full_path,
        userId: service_account.to_global_id.to_s,
        description: description,
        eventTypes: event_types,
        configPath: '.gitlab/duo/agents.yml',
        filter: filter
      }
    end

    subject(:execute) { post_graphql(query, current_user: current_user, variables: { input: input }.to_json) }

    it 'persists the filter on the trigger' do
      execute

      expect(Ai::FlowTrigger.last.filter).to eq(filter)
    end

    it 'returns the filter on the response' do
      execute

      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger, :filter)).to eq(filter)
    end

    context 'when filter does not match the JSON schema' do
      let(:filter) { { 'pipeline_hooks' => { 'rules' => [{ 'field' => 'x' }] } } }

      it 'returns the validation error' do
        execute

        expect(graphql_data_at(:ai_flow_trigger_create, :errors).first).to include('Filter')
        expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger)).to be_nil
      end
    end
  end

  context 'when on-finish settings are provided' do
    let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:work_item]] }
    let(:query) do
      <<~MUTATION
        mutation($input: AiFlowTriggerCreateInput!) {
          aiFlowTriggerCreate(input: $input) {
            aiFlowTrigger { id statusOnFinish readyMergeRequestsOnFinish }
            errors
          }
        }
      MUTATION
    end

    let(:input) do
      {
        projectPath: project.full_path,
        userId: service_account.to_global_id.to_s,
        description: description,
        eventTypes: event_types,
        configPath: '.gitlab/duo/agents.yml',
        filter: {
          'work_item' => {
            'rules' => [
              { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
              { 'field' => 'status.name', 'operator' => 'in', 'value' => ['Planning'] }
            ]
          }
        },
        statusOnFinish: 'In review',
        readyMergeRequestsOnFinish: true
      }
    end

    subject(:execute) { post_graphql(query, current_user: current_user, variables: { input: input }.to_json) }

    it 'persists and returns the settings' do
      execute

      expect(Ai::FlowTrigger.last).to have_attributes(status_on_finish: 'In review',
        ready_merge_requests_on_finish: true)
      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger))
        .to include('statusOnFinish' => 'In review', 'readyMergeRequestsOnFinish' => true)
    end
  end

  context 'when goals are provided' do
    # Build the query by hand and pass the variables as a raw JSON string so that
    # `prepare_variables` does not camelize the event-type keys inside the
    # JSON-typed `goals` argument.
    let(:goals) { { 'mention' => 'Summarise the discussion so far.' } }

    let(:query) do
      <<~MUTATION
        mutation($input: AiFlowTriggerCreateInput!) {
          aiFlowTriggerCreate(input: $input) {
            aiFlowTrigger { id goals }
            errors
          }
        }
      MUTATION
    end

    let(:input) do
      {
        projectPath: project.full_path,
        userId: service_account.to_global_id.to_s,
        description: description,
        eventTypes: event_types,
        configPath: '.gitlab/duo/agents.yml',
        goals: goals
      }
    end

    subject(:execute) { post_graphql(query, current_user: current_user, variables: { input: input }.to_json) }

    it 'persists the goals on the trigger' do
      execute

      expect(Ai::FlowTrigger.last.goals).to eq(goals)
    end

    it 'returns the goals on the response' do
      execute

      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger, :goals)).to eq(goals)
    end

    context 'when a goal names an event type the trigger does not use' do
      let(:goals) { { 'assign' => 'Triage this issue.' } }

      it 'returns the validation error' do
        execute

        expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to contain_exactly(
          format(
            s_('AICatalog|Instructions cannot be set for an event type the trigger does not use: %{event_types}.'),
            event_types: 'assign'
          )
        )
        expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger)).to be_nil
      end
    end
  end

  context 'when using catalog item configuration' do
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog).and_return(true)
      stub_validate_config_service
    end

    context 'with valid catalog item parameters' do
      let(:params) do
        {
          project_path: project.full_path,
          description: description,
          event_types: event_types,
          ai_catalog_item_consumer_id: item_consumer.to_global_id
        }
      end

      it 'creates a flow trigger with catalog item' do
        execute

        trigger = Ai::FlowTrigger.last
        expect(trigger).to have_attributes(
          description: description,
          project_id: project.id,
          event_types: event_types,
          ai_catalog_item_consumer_id: item_consumer.id,
          config_path: nil
        )
      end

      it 'returns the new trigger with catalog item data' do
        execute

        expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger)).to match a_hash_including(
          'description' => description,
          'eventTypes' => event_types,
          'configPath' => nil,
          'configUrl' => nil,
          'aiCatalogItemConsumer' => a_hash_including('id' => item_consumer.to_global_id.to_s),
          'project' => a_hash_including('id' => project.to_global_id.to_s),
          'user' => a_hash_including('id' => item_consumer.active_service_account.to_global_id.to_s)
        )
      end

      context 'when the user_id param is explicitly set to nil' do
        let(:params) { super().merge(user_id: nil) }

        it 'creates the new trigger with the correct user set' do
          expect { execute }.to change { Ai::FlowTrigger.count }

          expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger, :user, :id))
            .to eq(item_consumer.active_service_account.to_global_id.to_s)
        end
      end

      context 'when the user_id param is also included' do
        let(:params) { super().merge(user_id: item_consumer.active_service_account.to_global_id) }

        it 'creates a flow trigger with catalog items, without setting the user_id' do
          execute

          trigger = Ai::FlowTrigger.last
          expect(trigger).to have_attributes(
            description: description,
            user_id: nil,
            project_id: project.id,
            event_types: event_types,
            ai_catalog_item_consumer_id: item_consumer.id,
            config_path: nil
          )
        end
      end
    end

    context 'with a foundational flow item consumer' do
      let(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: foundational_flow_reference) }
      let(:foundational_item_consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)
      end

      let(:params) do
        {
          project_path: project.full_path,
          description: description,
          event_types: event_types,
          ai_catalog_item_consumer_id: foundational_item_consumer.to_global_id
        }
      end

      context 'when the flow is workplan/v1' do
        let(:foundational_flow_reference) { 'workplan/v1' }

        context 'with supported events' do
          let(:event_types) { Ai::FlowTrigger::EVENT_TYPES.values_at(:mention, :assign, :work_item) }

          it 'creates a flow trigger for the mention, assign and work item events' do
            expect { execute }.to change { Ai::FlowTrigger.count }.by(1)

            expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to be_empty
            expect(Ai::FlowTrigger.last).to have_attributes(
              event_types: event_types,
              ai_catalog_item_consumer_id: foundational_item_consumer.id
            )
          end
        end

        context 'with an unsupported event' do
          let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]] }

          it 'returns the unsupported events error' do
            expect { execute }.not_to change { Ai::FlowTrigger.count }

            expect(graphql_data_at(:ai_flow_trigger_create, :errors).first).to include(
              s_('AICatalog|include some types that this foundational flow does not support')
            )
          end
        end
      end
    end

    context 'with invalid catalog item parameters' do
      let(:params) do
        {
          project_path: project.full_path,
          description: description,
          event_types: event_types,
          config_path: '.gitlab/duo/agents.yml',
          ai_catalog_item_consumer_id: item_consumer.to_global_id
        }
      end

      it 'returns an error' do
        execute

        expect(graphql_data_at(:ai_flow_trigger_create, :errors).first).to include(
          'Exactly one of config_path, ai_catalog_item_consumer must be present'
        )
      end
    end
  end

  context 'with the scheduled event type on an unsupported target' do
    let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }
    let(:unsupported_target_message) do
      s_('AICatalog|Scheduled automations are not supported for this flow')
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog).and_return(true)
      stub_validate_config_service
    end

    shared_examples 'a rejected scheduled event type' do
      it 'returns the error without creating a trigger', :aggregate_failures do
        expect { execute }.not_to change { Ai::FlowTrigger.count }

        expect(graphql_data_at(:ai_flow_trigger_create, :errors))
          .to contain_exactly(a_string_including(unsupported_target_message))
      end
    end

    context 'with an external agent' do
      let_it_be(:external_agent_parent) do
        create(:ai_catalog_item_consumer, :parent_item_consumer,
          group: project.root_ancestor, service_account: service_account,
          item: create(:ai_catalog_third_party_flow))
      end

      let_it_be(:external_agent_consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer,
          project: project, parent_item_consumer: external_agent_parent, item: external_agent_parent.item)
      end

      let(:params) do
        {
          project_path: project.full_path,
          description: description,
          event_types: event_types,
          ai_catalog_item_consumer_id: external_agent_consumer.to_global_id
        }
      end

      before_all do
        project.add_maintainer(service_account)
      end

      it_behaves_like 'a rejected scheduled event type'
    end

    context 'with a configuration file flow' do
      it_behaves_like 'a rejected scheduled event type'
    end
  end

  context 'with a group' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_maintainer) { create(:user, maintainer_of: group) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }

    let(:current_user) { group_maintainer }
    let(:params) do
      {
        group_path: group.full_path,
        description: description,
        event_types: event_types,
        ai_catalog_item_consumer_id: item_consumer.to_global_id
      }
    end

    before do
      stub_validate_config_service
    end

    it 'creates a group trigger and audits it on the group', :aggregate_failures do
      expect { execute }.to change { Ai::FlowTrigger.count }.by(1)

      expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to be_empty
      expect(graphql_data_at(:ai_flow_trigger_create, :ai_flow_trigger, :group, :id)).to eq(group.to_global_id.to_s)
      expect(Ai::FlowTrigger.last).to have_attributes(
        group_id: group.id, project_id: nil, ai_catalog_item_consumer_id: item_consumer.id
      )
      expect(AuditEventReader.last).to have_attributes(entity_type: 'Group', entity_id: group.id)
    end

    context 'when the user is a group developer' do
      let(:current_user) { create(:user, developer_of: group) }

      it_behaves_like 'an authorization failure'
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it_behaves_like 'an authorization failure'
    end

    context 'when the item consumer already has a trigger' do
      before do
        create(:ai_flow_trigger, :for_inheritance_consumer, group: group, ai_catalog_item_consumer: item_consumer)
      end

      it 'returns the validation error' do
        expect { execute }.not_to change { Ai::FlowTrigger.count }

        expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to contain_exactly(
          s_('AICatalog|This group configuration already has a trigger')
        )
      end
    end

    context 'with the scheduled event type' do
      let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }

      it 'returns the service error' do
        expect { execute }.not_to change { Ai::FlowTrigger.count }

        expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to contain_exactly(
          'Scheduled automations are not supported for group configurations'
        )
      end
    end

    context 'with a configuration file flow' do
      let(:params) do
        { group_path: group.full_path, description: description, event_types: event_types,
          config_path: '.gitlab/duo/agents.yml' }
      end

      it 'returns the validation error' do
        expect { execute }.not_to change { Ai::FlowTrigger.count }

        expect(graphql_data_at(:ai_flow_trigger_create, :errors)).to contain_exactly(
          "A group trigger must use the group's inheritance configuration"
        )
      end
    end

    context 'when both projectPath and groupPath are given' do
      let(:params) { super().merge(project_path: project.full_path) }

      it 'returns the argument error' do
        expect { execute }.not_to change { Ai::FlowTrigger.count }

        expect(graphql_errors.first['message']).to eq(
          'One and only one of [projectPath, groupPath] arguments is required.'
        )
      end
    end

    context 'with granular token permissions' do
      it_behaves_like 'authorizing granular token permissions for GraphQL', :create_ai_flow_trigger do
        let(:user) { current_user }
        let(:boundary_object) { group }
        let(:authz_mutation) { graphql_mutation(:ai_flow_trigger_create, params, 'errors') }
        let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
      end
    end
  end

  it_behaves_like 'an AI Catalog save rate limited mutation', :ai_flow_trigger_create, :ai_flow_trigger do
    let(:service_class) { ::Ai::FlowTriggers::CreateService }
  end
end
