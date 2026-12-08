# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::CreateService, feature_category: :dap_triggers do
  include_context 'with scheduled triggers available'

  include Ai::Catalog::TestHelpers
  include AfterNextHelpers

  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:different_group) { create(:group) }
  let_it_be(:human_user) { create(:user, maintainer_of: project) }
  let_it_be(:composite_identity_enforced) { false }
  let_it_be(:service_account_provisioned_by_group) do
    create(:service_account, developer_of: project, provisioned_by_group: project.group,
      composite_identity_enforced: composite_identity_enforced)
  end

  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

  let(:current_user) { human_user }
  let(:service_account) { service_account_provisioned_by_group }

  let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:mention]] }
  let(:params) do
    { user_id: service_account.id, event_types: event_types, config_path: ".gitlab/duo/flow.yml",
      description: "some flow" }
  end

  let(:service) { described_class.new(project: project, current_user: current_user) }

  before do
    stub_ee_application_setting(duo_features_enabled: true)
    allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    ::Ai::Setting.for_organization(project.organization).update!(duo_core_features_enabled: true)
    stub_validate_config_service
  end

  describe '#initialize' do
    it 'rejects a generic authorization bypass' do
      expect do
        described_class.new(
          project: project,
          current_user: current_user,
          authorization_context: :skip_authorization
        )
      end.to raise_error(ArgumentError, 'Invalid inherited foundational-flow authorization context')
    end
  end

  context 'with a group' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_maintainer) { create(:user, maintainer_of: group) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }

    let(:current_user) { group_maintainer }
    let(:params) do
      { event_types: event_types, ai_catalog_item_consumer_id: item_consumer.id, description: 'group flow' }
    end

    let(:service) { described_class.new(group: group, current_user: current_user) }

    it 'creates a group trigger and audits it on the group', :aggregate_failures do
      response = service.execute(params)

      expect(response).to be_success
      expect(response.payload).to have_attributes(
        group_id: group.id, project_id: nil, ai_catalog_item_consumer_id: item_consumer.id
      )
      expect(AuditEventReader.last).to have_attributes(entity_type: 'Group', entity_id: group.id)
    end

    it 'locks the item consumer before it inserts the trigger' do
      recorder = ActiveRecord::QueryRecorder.new { service.execute(params) }
      lock_index = recorder.log.index { |sql| sql.match?(/FROM "ai_catalog_item_consumers".*FOR UPDATE/) }
      insert_index = recorder.log.index { |sql| sql.start_with?('INSERT INTO "ai_flow_triggers"') }

      expect(lock_index).to be < insert_index
    end

    context 'when the user is a group developer' do
      let(:current_user) { create(:user, developer_of: group) }

      it 'returns an unauthorized error' do
        response = service.execute(params)

        expect(response).to be_error
        expect(response.reason).to eq(:unauthorized)
      end
    end

    context 'when the item consumer is not the group inheritance consumer' do
      where(:consumer_id) do
        [
          [lazy { create(:ai_catalog_item_consumer, :inheritance, group: create(:group)).id }],
          [non_existing_record_id]
        ]
      end

      with_them do
        let(:params) { super().merge(ai_catalog_item_consumer_id: consumer_id) }

        it 'does not lock a consumer or create a trigger', :aggregate_failures do
          response = nil
          recorder = ActiveRecord::QueryRecorder.new do
            expect { response = service.execute(params) }.not_to change { Ai::FlowTrigger.count }
          end

          expect(response).to be_error
          expect(recorder.log).not_to include(a_string_matching(/FROM "ai_catalog_item_consumers".*FOR UPDATE/))
        end
      end
    end

    context 'without an item consumer' do
      let(:params) { { event_types: event_types, config_path: '.gitlab/duo/agents.yml', description: 'group flow' } }

      it 'returns an error without creating a trigger', :aggregate_failures do
        response = nil
        expect { response = service.execute(params) }.not_to change { Ai::FlowTrigger.count }

        expect(response).to be_error
        expect(response.message).to eq("A group trigger must use the group's inheritance configuration")
        expect(response.reason).to eq(:validation_error)
      end
    end

    context 'with an autonomous event type' do
      let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }

      it 'returns an error before provisioning a service account' do
        expect(::Ai::FlowTriggers::ProvisionAutonomousServiceAccountService).not_to receive(:new)

        response = service.execute(params)

        expect(response).to be_error
        expect(response.message).to eq('Scheduled automations are not supported for group configurations')
      end
    end
  end

  describe '#execute' do
    it 'creates a flow trigger' do
      response = service.execute(params)
      expect(response).to be_success
      flow_trigger = response.payload

      expect(flow_trigger).to be_persisted
      expect(flow_trigger.user).to eq(service_account)
      expect(flow_trigger.event_types).to contain_exactly(Ai::FlowTrigger::EVENT_TYPES[:mention])
      expect(flow_trigger.project).to eq(project)
      expect(service_account.reload.composite_identity_enforced).to be(true)
    end

    it 'does not validate the flow configuration for a config_path trigger' do
      expect(::Ai::Catalog::Items::ValidateConfigService).not_to receive(:new)

      expect(service.execute(params)).to be_success
    end

    it 'emits a flow_trigger_created audit event on success' do
      expect { service.execute(params) }.to change { AuditEventReader.count }.by(1)

      audit_event = AuditEventReader.last
      trigger = Ai::FlowTrigger.last

      expect(audit_event).to have_attributes(
        author: current_user,
        entity_type: 'Project',
        entity_id: project.id,
        target_details: "#{trigger.description} (ID: #{trigger.id})"
      )
      expect(audit_event.details).to include(
        event_name: 'flow_trigger_created',
        target_type: 'Ai::FlowTrigger'
      )
    end

    it 'records the on-finish settings changes in the audit event' do
      rules = [
        { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
        { 'field' => 'status.name', 'operator' => 'in', 'value' => ['Planning'] }
      ]
      on_finish_params = params.merge(
        event_types: [Ai::FlowTrigger::EVENT_TYPES[:work_item]], filter: { 'work_item' => { 'rules' => rules } },
        status_on_finish: 'In review', ready_merge_requests_on_finish: true
      )

      expect(service.execute(on_finish_params)).to be_success

      expect(AuditEventReader.last.details[:on_finish_settings]).to eq(
        'status_on_finish' => { 'from' => nil, 'to' => 'In review' },
        'ready_merge_requests_on_finish' => { 'from' => false, 'to' => true }
      )
    end

    it 'records no on-finish settings when they do not change' do
      expect(service.execute(params)).to be_success

      expect(AuditEventReader.last.details).not_to have_key(:on_finish_settings)
    end

    it 'records the initial flow and service account in the audit event', :aggregate_failures do
      expect(service.execute(params)).to be_success

      details = AuditEventReader.last.details
      expect(details[:flow]).to eq(
        'from' => nil, 'to' => { 'type' => 'config_path', 'config_path' => params[:config_path] }
      )
      expect(details[:service_account]).to eq(
        'from' => nil, 'to' => { 'id' => service_account.id, 'username' => service_account.username }
      )
    end

    it 'records the initial active state when it differs from the column default', :aggregate_failures do
      expect(service.execute(params.merge(active: false))).to be_success

      expect(AuditEventReader.last.details[:active]).to eq('from' => true, 'to' => false)
    end

    it 'does not emit an audit event when creation fails' do
      invalid_params = params.merge(event_types: [99])
      expect { service.execute(invalid_params) }.not_to change { AuditEventReader.count }
    end

    it 'does not create a flow schedule for non-scheduled triggers' do
      expect { service.execute(params) }.not_to change { Ai::FlowSchedule.count }
    end

    context 'when the trigger is scheduled with schedule config' do
      let_it_be(:scheduled_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

      let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }
      let(:params) do
        { ai_catalog_item_consumer_id: scheduled_consumer.id, event_types: event_types,
          description: 'some flow',
          filter: { 'scheduled' => { 'frequency' => 'DAILY', 'minute' => 30, 'hour' => 14 } } }
      end

      before_all do
        project.add_developer(scheduled_consumer.active_service_account)
      end

      it 'materializes a flow schedule from the filter' do
        response = service.execute(params)

        expect(response).to be_success
        expect(response.payload.flow_schedules.first).to have_attributes(
          cron: '30 14 * * *',
          project_id: project.id,
          active: true
        )
      end

      it 'records the initial schedule in the audit event', :aggregate_failures do
        expect(service.execute(params)).to be_success

        expect(AuditEventReader.last.details[:schedule]).to eq(
          'from' => nil, 'to' => { 'frequency' => 'DAILY', 'minute' => 30, 'hour' => 14 }
        )
      end

      it 'records the initial instructions in the audit event' do
        expect(service.execute(params.merge(goals: { 'scheduled' => 'triage the backlog' }))).to be_success

        expect(AuditEventReader.last.details[:goals]).to eq(
          'from' => {}, 'to' => { 'scheduled' => 'triage the backlog' }
        )
      end

      context "when the flow's account holds a role the editor cannot assign" do
        let_it_be(:owner_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

        before_all do
          project.add_owner(owner_consumer.active_service_account)
        end

        it 'refuses instructions', :aggregate_failures do
          response = nil

          expect do
            response = service.execute(params.merge(ai_catalog_item_consumer_id: owner_consumer.id,
              goals: { 'scheduled' => 'triage the backlog' }))
          end.not_to change { Ai::FlowTrigger.count }

          expect(response.reason).to eq(described_class::ERROR_REASON_INSUFFICIENT_SERVICE_ACCOUNT_ACCESS)
          expect(response.message).to eq(
            'Instructions cannot be changed on a scheduled automation that runs with more permissions than your own'
          )
        end
      end

      context 'when the ai_flow_schedules feature flag is disabled' do
        before do
          stub_feature_flags(ai_flow_schedules: false)
        end

        it 'does not materialize a flow schedule' do
          expect { service.execute(params) }.not_to change { Ai::FlowSchedule.count }
        end
      end

      context 'when materializing the flow schedule fails' do
        before do
          allow_next_instance_of(::Ai::FlowSchedules::SyncFromTriggerService) do |sync_service|
            allow(sync_service).to receive(:execute).and_return(ServiceResponse.error(message: 'sync failed'))
          end
        end

        it 'still creates the flow trigger and logs the sync error' do
          allow(Gitlab::AppLogger).to receive(:error)

          response = service.execute(params)

          expect(response).to be_success
          expect(response.payload).to be_persisted
          expect(Gitlab::AppLogger).to have_received(:error).with(
            hash_including(
              message: 'Failed to sync the flow schedule for the flow trigger',
              error_message: 'sync failed'
            )
          )
        end
      end
    end

    context 'when ai_catalog_create_third_party_flows is disabled' do
      before do
        stub_feature_flags(ai_catalog_create_third_party_flows: false)
      end

      it 'returns an error' do
        response = service.execute(params)

        expect(response).to be_error
        expect(response.message).to include('You have insufficient permissions')
        expect(response.reason).to eq(:unauthorized)
      end
    end

    context 'when using invalid params' do
      let(:event_types) { [99] }

      it 'returns the error' do
        response = service.execute(params)
        expect(response).not_to be_success
        expect(response.message)
          .to include(format(s_('AICatalog|include invalid types: %{event_types}'), event_types: '99'))
        expect(response.reason).to eq(:validation_error)
      end
    end

    context 'when the event types include security_policy, which only a security policy sets' do
      let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:security_policy]] }

      it 'returns an error and creates nothing' do
        response = nil
        expect { response = service.execute(params) }.not_to change { Ai::FlowTrigger.count }

        expect(response).not_to be_success
        expect(response.message).to include('Security policy triggers are managed by security policies')
        expect(response.reason).to eq(:validation_error)
      end
    end

    context 'when the current_user is not a maintainer of the project' do
      let(:current_user) { create(:user, developer_of: project) }

      it 'returns an error and does not create the flow trigger' do
        response = service.execute(params)
        expect(response).not_to be_success
        expect(response.reason).to eq(:unauthorized)
      end
    end

    context 'when only create_ai_flow_trigger is denied' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(current_user, :create_ai_flow_trigger, project).and_return(false)
      end

      it 'returns an error and does not create the flow trigger' do
        response = service.execute(params)
        expect(response).not_to be_success
        expect(response.reason).to eq(:unauthorized)
      end
    end

    context 'when the provisioning group is not the root ancestor of the project' do
      let(:service_account) { create(:service_account, developer_of: project, provisioned_by_group: different_group) }

      it 'returns an error and does not create the flow trigger' do
        response = service.execute(params)
        expect(response).not_to be_success
      end
    end

    context 'with inherited foundational-flow authorization' do
      let(:inherited_project) { create(:project, :in_group) }
      let(:root_group) { inherited_project.root_ancestor }
      let(:foundational_flow) do
        create(
          :ai_catalog_flow,
          :public,
          :with_released_version,
          organization: root_group.organization,
          foundational_flow_reference: 'developer/v1'
        )
      end

      let(:inherited_service_account) do
        create(:service_account, provisioned_by_group: root_group, composite_identity_enforced: true)
      end

      let(:parent_consumer) do
        create(:ai_catalog_item_consumer, group: root_group, item: foundational_flow,
          service_account: inherited_service_account)
      end

      let(:child_consumer) do
        create(:ai_catalog_item_consumer, project: inherited_project, item: foundational_flow,
          parent_item_consumer: parent_consumer)
      end

      let(:authorization_context) do
        Ai::Catalog::Flows::InheritedProjectAuthorization.new(
          project: inherited_project,
          item: foundational_flow,
          parent_consumer: parent_consumer,
          initiating_user: current_user
        )
      end

      let(:service) do
        described_class.new(
          project: inherited_project,
          current_user: current_user,
          authorization_context: authorization_context
        )
      end

      let(:params) do
        {
          description: "Foundational flow trigger for #{foundational_flow.name}",
          ai_catalog_item_consumer_id: child_consumer.id,
          event_types: foundational_flow.foundational_flow.triggers
        }
      end

      before do
        inherited_project.project_setting.update!(duo_foundational_flows_enabled: true, duo_features_enabled: true)
        create(:ai_catalog_enabled_foundational_flow, :for_project,
          project: inherited_project, catalog_item: foundational_flow)
      end

      it 'rejects a manually supplied service account' do
        response = service.execute(params.merge(user_id: inherited_service_account.id))

        expect(response).to be_error
        expect(response.reason).to eq(:unauthorized)
        expect(child_consumer.reload.flow_trigger).to be_nil
      end

      it 'reloads the project before creating a trigger' do
        other_group = create(:group, organization: root_group.organization)
        authorization_context
        inherited_project.root_ancestor
        Project.where(id: inherited_project.id).update_all(namespace_id: other_group.id)

        expect { service.execute(params) }.not_to change { Ai::FlowTrigger.where(project: inherited_project).count }
      end

      it 'does not validate the flow configuration for a foundational flow' do
        expect(::Ai::Catalog::Items::ValidateConfigService).not_to receive(:new)

        expect(service.execute(params)).to be_success
      end
    end

    context 'when using catalog item configuration' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

      let(:item_consumer_id) { item_consumer.id }

      let(:catalog_params) do
        {
          event_types: event_types,
          description: "catalog flow trigger",
          ai_catalog_item_consumer_id: item_consumer_id
        }
      end

      it 'creates a flow trigger with catalog item' do
        response = service.execute(catalog_params)
        expect(response).to be_success
        flow_trigger = response.payload

        expect(flow_trigger).to be_persisted
        expect(flow_trigger.ai_catalog_item_consumer).to eq(item_consumer)
        expect(flow_trigger.config_path).to be_nil
      end

      it 'records the initial flow descriptor pointing at the catalog item' do
        expect(service.execute(catalog_params)).to be_success

        expect(AuditEventReader.last.details[:flow]).to eq(
          'from' => nil,
          'to' => {
            'type' => 'ai_catalog_item',
            'ai_catalog_item_consumer_id' => item_consumer.id,
            'name' => item_consumer.item.name
          }
        )
      end

      it 'records the shared account the catalog item runs as', :aggregate_failures do
        expect(service.execute(catalog_params)).to be_success

        account = item_consumer.active_service_account
        expect(AuditEventReader.last.details[:service_account]).to eq(
          'from' => nil, 'to' => { 'id' => account.id, 'username' => account.username }
        )
      end

      # An autonomous trigger's dedicated account takes the role the flow's own
      # account holds, so there has to be one to read.
      context 'with an autonomous event type' do
        let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }

        it 'refuses when the flow account is not a project member' do
          response = nil

          expect { response = service.execute(catalog_params.merge(goals: { 'scheduled' => 'triage the backlog' })) }
            .not_to change { Ai::FlowTrigger.count }

          expect(response).to be_error
          expect(response.message).to include("The flow's service account is not a member of this project")
          expect(response.reason).to eq(:validation_error)
        end

        context 'when the flow account is a project member' do
          before_all do
            project.add_developer(item_consumer.active_service_account)
          end

          it 'provisions the dedicated account at the flow account role' do
            response = service.execute(catalog_params)

            expect(response).to be_success
            expect(project.member(response.payload.autonomous_service_account).access_level)
              .to eq(Gitlab::Access::DEVELOPER)
          end

          it 'records the dedicated account in the audit event', :aggregate_failures do
            response = service.execute(catalog_params)

            expect(response).to be_success
            account = response.payload.autonomous_service_account
            expect(AuditEventReader.last.details[:service_account]).to eq(
              'from' => nil, 'to' => { 'id' => account.id, 'username' => account.username }
            )
          end

          # The provisioning failure has to surface as the trigger's failure, or the
          # trigger is created pointing at no account and fails at run time instead.
          context 'when provisioning the dedicated account fails' do
            before do
              allow_next_instance_of(::Ai::FlowTriggers::ProvisionAutonomousServiceAccountService) do |provisioner|
                allow(provisioner).to receive(:execute).and_return(ServiceResponse.error(message: 'seat limit'))
              end
            end

            it 'returns the provisioning error without creating the trigger' do
              response = nil

              expect { response = service.execute(catalog_params) }.not_to change { Ai::FlowTrigger.count }

              expect(response).to be_error
              expect(response.message).to eq('seat limit')
            end
          end

          it 'provisions with a blank description error rather than failing' do
            response = service.execute(catalog_params.except(:description))

            expect(response).to be_error
            expect(response.message).to include("Description can't be blank")
          end
        end
      end

      context 'when event_types are omitted entirely' do
        it 'provisions no account and fails validation' do
          response = nil

          expect { response = service.execute(catalog_params.except(:event_types)) }
            .to not_change { Ai::FlowTrigger.count }
            .and not_change { User.where(user_type: :service_account).count }

          expect(response).to be_error
          expect(response.reason).to eq(:validation_error)
          expect(response.message).to include("Event types can't be blank")
        end
      end

      context 'when the custom flow configuration is invalid' do
        before do
          allow_next(::Ai::Catalog::Items::ValidateConfigService)
            .to receive(:execute)
            .and_return(ServiceResponse.error(
              message: ['Component missing input variables: goal'],
              reason: ::Ai::DuoWorkflow::DuoWorkflowService::Client::ERROR_REASON_INVALID_FLOW_CONFIG
            ))
        end

        it 'returns an error and does not create the flow trigger' do
          expect { service.execute(catalog_params) }.not_to change { Ai::FlowTrigger.count }

          response = service.execute(catalog_params)
          expect(response).to be_error
          expect(response.message)
            .to include('Cannot add trigger events because the custom flow configuration is invalid')
          expect(response.reason).to eq(::Ai::DuoWorkflow::DuoWorkflowService::Client::ERROR_REASON_INVALID_FLOW_CONFIG)
        end

        it 'does not emit an audit event' do
          expect { service.execute(catalog_params) }.not_to change { AuditEventReader.count }
        end
      end

      context 'when Duo Workflow Service is unavailable' do
        before do
          allow_next(::Ai::Catalog::Items::ValidateConfigService)
            .to receive(:execute)
            .and_return(ServiceResponse.error(
              message: 'Unable to validate flow configuration. Duo Workflow Service is currently unavailable.',
              reason: ::Ai::DuoWorkflow::DuoWorkflowService::Client::ERROR_REASON_SERVICE_UNAVAILABLE
            ))
        end

        it 'passes through the service-unavailable error and does not create the flow trigger' do
          expect { service.execute(catalog_params) }.not_to change { Ai::FlowTrigger.count }

          response = service.execute(catalog_params)
          expect(response).to be_error
          expect(response.message)
            .to include('Unable to validate flow configuration. Duo Workflow Service is currently unavailable.')
          expect(response.reason).to eq(::Ai::DuoWorkflow::DuoWorkflowService::Client::ERROR_REASON_SERVICE_UNAVAILABLE)
        end
      end

      context 'when the custom flow has no pinned version' do
        before do
          allow_next_found_instance_of(::Ai::Catalog::ItemConsumer) do |consumer|
            allow(consumer).to receive(:pinned_version).and_return(nil)
          end

          allow_next(::Ai::Catalog::Items::ValidateConfigService).to receive(:execute).and_call_original
        end

        it 'returns an error and does not create the flow trigger' do
          expect { service.execute(catalog_params) }.not_to change { Ai::FlowTrigger.count }

          response = service.execute(catalog_params)
          expect(response).to be_error
          expect(response.message)
            .to include('Cannot add trigger events because the custom flow configuration is invalid')
        end
      end

      context 'when ai_catalog_create_third_party_flows is disabled' do
        before do
          stub_feature_flags(ai_catalog_create_third_party_flows: false)
        end

        it 'creates a flow trigger with catalog item' do
          response = service.execute(catalog_params)
          expect(response).to be_success
          flow_trigger = response.payload

          expect(flow_trigger).to be_persisted
          expect(flow_trigger.ai_catalog_item_consumer).to eq(item_consumer)
          expect(flow_trigger.config_path).to be_nil
        end

        context 'when the item consumer does not exist' do
          let(:item_consumer_id) { non_existing_record_id }

          it 'returns an error' do
            response = service.execute(catalog_params)
            expect(response).to be_error
            expect(response.message).to include("Ai catalog item consumer can't be blank")
          end
        end

        context 'when the item consumer is nil' do
          let(:item_consumer_id) { nil }

          it 'returns an error' do
            response = service.execute(catalog_params)
            expect(response).to be_error
            expect(response.message).to include("Ai catalog item consumer can't be blank")
          end
        end
      end

      context 'when also passing a matching user_id' do
        let(:catalog_params) { super().merge(user_id: item_consumer.active_service_account.id) }

        it 'creates a flow trigger with catalog item' do
          response = service.execute(catalog_params)
          expect(response).to be_success
          flow_trigger = response.payload

          expect(flow_trigger).to be_persisted
          expect(flow_trigger.ai_catalog_item_consumer).to eq(item_consumer)
          expect(flow_trigger.user).to be_nil
        end
      end

      context 'when also passing an unrelated user_id' do
        let_it_be(:other_service_account) { create(:service_account, provisioned_by_group: project.group) }

        let(:catalog_params) { super().merge(user_id: other_service_account.id) }

        it 'returns an error' do
          response = service.execute(catalog_params)
          expect(response).to be_error
          expect(response.reason).to eq(:service_account_mismatch)
          expect(response.message).to eq(
            'The service account does not belong to the configuration for the agent or flow ' \
              'associated with this project'
          )
        end
      end
    end

    context 'with invalid catalog item parameters' do
      let_it_be(:other_project) { create(:project, :in_group) }
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: other_project) }

      let(:catalog_params) do
        {
          user_id: service_account.id,
          event_types: event_types,
          description: "catalog flow trigger",
          ai_catalog_item_consumer_id: item_consumer.id
        }
      end

      it 'returns an error' do
        response = service.execute(catalog_params)
        expect(response).to be_error
        expect(response.message).to include('The service account does not belong to the configuration')
      end
    end

    context 'when the user has a Developer-based custom role with admin_ai_catalog_item_consumer' do
      let_it_be(:custom_role_user) { create(:user) }
      let_it_be(:custom_role) do
        create(:member_role, :developer, :admin_ai_catalog_item_consumer, namespace: project.group)
      end

      let_it_be(:custom_role_membership) do
        create(:project_member, :developer, member_role: custom_role, user: custom_role_user, project: project)
      end

      let(:current_user) { custom_role_user }

      before do
        stub_licensed_features(custom_roles: true)
      end

      it 'creates a mention trigger' do
        response = service.execute(params)

        expect(response).to be_success
        expect(response.payload.autonomous_service_account_id).to be_nil
      end

      context 'when creating a scheduled trigger' do
        let_it_be(:scheduled_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }

        let(:event_types) { [Ai::FlowTrigger::EVENT_TYPES[:scheduled]] }
        let(:params) do
          {
            ai_catalog_item_consumer_id: scheduled_consumer.id,
            event_types: event_types,
            description: 'some flow',
            filter: { 'scheduled' => { 'frequency' => 'DAILY', 'hour' => 9, 'minute' => 0, 'timezone' => 'Etc/UTC' } }
          }
        end

        before_all do
          project.add_developer(scheduled_consumer.active_service_account)
        end

        it 'fails to provision a dedicated service account' do
          response = nil

          expect { response = service.execute(params) }
            .to not_change { Ai::FlowTrigger.count }
            .and not_change { User.count }

          expect(response).to be_error
          expect(response.reason).to eq(:account_not_provisioned)
          expect(response.message).to eq(
            'Scheduled automations run as their own service account, and you do not have permission to create ' \
              'one in this project'
          )
        end

        context 'with a Maintainer' do
          let(:current_user) { human_user }

          it 'succeeds' do
            response = service.execute(params)

            expect(response).to be_success
          end
        end
      end
    end
  end
end
