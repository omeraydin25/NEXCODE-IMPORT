# frozen_string_literal: true

require 'spec_helper'
require_relative './shared_examples/events_tracking'

RSpec.describe Ai::Catalog::ItemConsumers::UpdateService, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  it_behaves_like 'ItemConsumers::EventsTracking' do
    subject { described_class.new(build(:ai_catalog_item_consumer), build(:user), {}) }
  end

  before do
    enable_ai_catalog
  end

  describe '#execute' do
    let_it_be(:developer) { create(:user) }
    let_it_be(:maintainer) { create(:user) }
    let_it_be(:group) { create(:group, developers: developer, maintainers: maintainer) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:item_project, freeze: false) { create(:project, maintainers: maintainer, group: group) }
    let_it_be(:item, freeze: false) { create(:ai_catalog_item, :public, project: item_project) }

    let(:pinned_version_prefix) { latest_released_version.version }
    let(:params) { { pinned_version_prefix: pinned_version_prefix } }

    subject(:response) { described_class.new(item_consumer, user, params).execute }

    shared_examples 'error' do |message:|
      it 'does not change the item consumer and returns the error message' do
        expect { response }.not_to change { item_consumer.reload.attributes }
        expect(response).to be_error
        expect(response.message).to contain_exactly(message)
      end

      it 'does not track internal event' do
        expect { response }.not_to trigger_internal_events('update_ai_catalog_item_consumer')
      end

      it 'does not create an audit event' do
        expect { response }.not_to change { AuditEventReader.count }
      end
    end

    shared_examples 'Ai::Catalog::ItemConsumers::UpdateService' do
      let_it_be(:older_released_version, freeze: false) do
        create(:ai_catalog_item_version, :released, item: item_consumer.item, version: '1.0.0', project: item_project)
      end

      let_it_be(:latest_released_version, freeze: false) do
        create(:ai_catalog_item_version, :released, item: item_consumer.item, version: '2.0.0', project: item_project)
      end

      let_it_be(:latest_draft_version) do
        create(:ai_catalog_item_version, :draft, item: item_consumer.item, version: '3.0.0', project: item_project)
      end

      context 'when user does not have permission' do
        let(:user) { developer }

        it_behaves_like 'error', message: "You don't have permission to update this configuration"
      end

      context 'when user has permission' do
        let(:user) { maintainer }

        it 'returns success response' do
          expect(response).to be_success
        end

        it 'updates the item consumer' do
          expect { response }
            .to change { item_consumer.reload.pinned_version_prefix }
            .to(latest_released_version.version)
        end

        it 'tracks internal event on successful update' do
          stub_event_properties_builder

          expect { response }.to trigger_internal_events('update_ai_catalog_item_consumer').with(
            user: maintainer,
            project: item_consumer.project,
            namespace: item_consumer.group,
            additional_properties: item_consumer_event_properties
          ).and increment_usage_metrics('counts.count_total_update_ai_catalog_item_consumer')
        end

        it 'creates an audit event with correct attributes', :aggregate_failures do
          item_consumer.reload
          item = item_consumer.item
          event_name = "update_enabled_ai_catalog_#{item.item_type}"
          custom_message = "Updated enabled AI #{item.human_item_type} " \
            "to version #{pinned_version_prefix}"

          expect { response }.to change { AuditEventReader.count }.by(1)
          expect(AuditEventReader.last).to have_attributes(
            author: maintainer,
            target_details: "#{item_consumer.item.name} (ID: #{item_consumer.item.id})",
            details: include(
              event_name: event_name,
              target_type: 'Ai::Catalog::Item',
              custom_message: custom_message
            )
          )
        end

        context 'when the pinned_version_prefix is of a draft version' do
          let(:pinned_version_prefix) { latest_draft_version.version }

          it_behaves_like 'error',
            message: 'pinned_version_prefix must resolve to a released version of the agent or flow'
        end

        context 'when the pinned_version_prefix is not of a version that exists' do
          let(:pinned_version_prefix) { '12.34.56' }

          it_behaves_like 'error',
            message: 'pinned_version_prefix must resolve to a released version of the agent or flow'
        end

        context 'when the pinned_version_prefix is of an older released version' do
          let(:pinned_version_prefix) { older_released_version.version }

          it 'returns success and updates the item consumer to the older released version',
            :aggregate_failures do
            expect(response).to be_success
            expect(item_consumer.reload.pinned_version_prefix).to eq(older_released_version.version)
          end
        end

        context 'when the pinned_version_prefix is nil' do
          let(:pinned_version_prefix) { nil }

          it_behaves_like 'error',
            message: 'pinned_version_prefix must be present'
        end

        context 'when the pinned_version_prefix is not given' do
          let(:params) { super().except(:pinned_version_prefix) }

          it 'is successful, but a no-op' do
            # Note, will be a no-op until the service can update another attribute
            expect { response }.not_to change { item_consumer.reload.attributes }
            expect(response).to be_success
          end

          it 'does not create an audit event' do
            expect { response }.not_to change { AuditEventReader.count }
          end
        end

        context 'when the item consumer cannot be updated' do
          before do
            allow_next_instance_of(::Ai::Catalog::ItemConsumers::UpdateService) do |service|
              allow(service).to receive(:item_consumer).and_return(item_consumer)
            end

            allow(item_consumer).to receive(:update).and_return(false)
            item_consumer.errors.add(:base, 'Update failed')
          end

          it_behaves_like 'error', message: 'Update failed'
        end
      end
    end

    context 'with a project level item consumer' do
      let_it_be_with_reload(:item_consumer) do
        create(:ai_catalog_item_consumer, project: project, item: item, pinned_version_prefix: '1.0.0')
      end

      it_behaves_like 'Ai::Catalog::ItemConsumers::UpdateService'

      context 'when the item consumer belongs to the same project that owns the item' do
        let(:user) { maintainer }

        before_all do
          item_consumer.update!(project: item_project)
        end

        context 'when pinned_version_prefix is nil' do
          let(:pinned_version_prefix) { nil }

          it 'updates the pinned_version_prefix to nil' do
            expect(response).to be_success
            expect(item_consumer.reload.pinned_version_prefix).to be_nil
          end
        end

        context 'when pinned_version_prefix is a valid version' do
          let_it_be(:latest_released_version, freeze: false) do
            create(:ai_catalog_item_version, :released, item: item, version: '2.0.0', project: item_project)
          end

          let(:pinned_version_prefix) { latest_released_version.version }

          it 'automatically sets pinned_version_prefix to nil for owner project' do
            expect(response).to be_success
            expect(item_consumer.reload.pinned_version_prefix).to be_nil
          end
        end
      end
    end

    context 'when the item is a skill' do
      let_it_be(:skill_item, freeze: false) { create(:ai_catalog_skill, :public, project: item_project) }
      let_it_be(:skill_version_1, freeze: false) do
        create(:ai_catalog_skill_version, :released, item: skill_item, version: '1.0.0', project: item_project)
      end

      let_it_be(:skill_version_2, freeze: false) do
        create(:ai_catalog_skill_version, :released, item: skill_item, version: '2.0.0', project: item_project)
      end

      let_it_be_with_reload(:item_consumer) do
        create(:ai_catalog_item_consumer, project: project, item: skill_item, pinned_version_prefix: '1.0.0')
      end

      let(:user) { maintainer }
      let(:pinned_version_prefix) { '2.0.0' }

      it 'creates an audit event', :aggregate_failures do
        expect { response }.to change { AuditEventReader.count }.by(1)
        expect(AuditEventReader.last.details).to include(
          event_name: 'update_enabled_ai_catalog_skill',
          custom_message: 'Updated enabled AI skill to version 2.0.0'
        )
      end
    end

    context 'when the item is a software_factory' do
      let_it_be(:factory_item, freeze: false) do
        create(:ai_catalog_software_factory, :restricted, project: item_project)
      end

      let_it_be(:factory_version_1, freeze: false) do
        create(:ai_catalog_software_factory_version, :released, item: factory_item, version: '1.0.0')
      end

      let_it_be(:factory_version_2, freeze: false) do
        create(:ai_catalog_software_factory_version, :released, item: factory_item, version: '2.0.0')
      end

      let_it_be_with_reload(:item_consumer) do
        create(:ai_catalog_item_consumer, project: project, item: factory_item, pinned_version_prefix: '2.0.0')
      end

      let(:user) { maintainer }
      let(:pinned_version_prefix) { '1.0.0' }

      it 'pins the earlier version and creates an audit event', :aggregate_failures do
        expect { response }.to change { AuditEventReader.count }.by(1)

        expect(response).to be_success
        expect(item_consumer.reload.pinned_version_prefix).to eq('1.0.0')
        expect(AuditEventReader.last.details).to include(
          event_name: 'update_enabled_ai_catalog_software_factory',
          custom_message: 'Updated enabled AI Software Factory to version 1.0.0'
        )
      end

      context 'when pinned_version_prefix is nil' do
        let(:pinned_version_prefix) { nil }

        it_behaves_like 'error', message: 'pinned_version_prefix must be present'
      end
    end

    context 'with a group level item consumer' do
      let_it_be_with_reload(:item_consumer) { create(:ai_catalog_item_consumer, group: group, item: item) }

      it_behaves_like 'Ai::Catalog::ItemConsumers::UpdateService'
    end

    context 'with a group level inheritance item consumer' do
      let_it_be(:flow_item, freeze: false) { create(:ai_catalog_flow, :public, project: item_project) }
      let_it_be_with_reload(:item_consumer) do
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: flow_item)
      end

      let_it_be(:released_version) do
        create(:ai_catalog_flow_version, :released, item: flow_item, version: '2.0.0', project: item_project)
      end

      let(:user) { maintainer }
      let(:params) { { pinned_version_prefix: '2.0.0' } }

      it 'tracks internal event with the inheritance kind' do
        stub_event_properties_builder

        expect { response }.to trigger_internal_events('update_ai_catalog_item_consumer').with(
          user: maintainer,
          project: nil,
          namespace: group,
          additional_properties: item_consumer_event_properties(consumer_kind: 'inheritance')
        )
      end

      it 'records the version update with the inheriting label', :aggregate_failures do
        expect { response }.to change { AuditEventReader.count }.by(1)
        expect(AuditEventReader.last.details).to include(
          event_name: 'update_enabled_ai_catalog_flow',
          custom_message: 'Updated enabled inheriting AI flow to version 2.0.0'
        )
      end
    end

    context 'when updating variables' do
      let_it_be(:flow_project) { create(:project, group: group, maintainers: maintainer) }
      let_it_be_with_reload(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: flow_project) }

      let(:user) { maintainer }
      let(:params) { { variables_attributes: [{ key: 'API_TOKEN', value: 'secret-value-1' }] } }

      it 'locks the item consumer row before inserting the variable' do
        recorder = ActiveRecord::QueryRecorder.new { expect(response).to be_success }

        lock_index = recorder.log.index do |sql|
          sql.include?('FOR NO KEY UPDATE') && sql.include?('"ai_catalog_item_consumers"')
        end
        insert_index = recorder.log.index { |sql| sql.include?('INSERT INTO "ai_catalog_item_consumer_variables"') }

        expect(lock_index).to be_present
        expect(insert_index).to be_present
        expect(lock_index).to be < insert_index
      end

      context 'when the same variable is listed twice' do
        let_it_be_with_reload(:variable) do
          create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, key: 'TWICE', value: 'old-value-1')
        end

        let(:params) do
          { variables_attributes: [{ id: variable.id, value: 'first-value-1' }, { id: variable.id, key: 'RENAMED' }] }
        end

        it 'refuses the request and changes nothing' do
          expect(response).to be_error
          expect(response.message).to contain_exactly('Variables cannot list the same variable more than once')
          expect(variable.reload).to have_attributes(key: 'TWICE', value: 'old-value-1')
        end
      end

      context 'when the user can configure the flow but not its variables' do
        before do
          stub_ability(user, item_consumer, update_ai_catalog_item_consumer_variable: false)
        end

        it 'refuses the variables' do
          expect { response }.not_to change { item_consumer.variables.count }

          expect(response).to be_error
          expect(response.message).to contain_exactly("You don't have permission to update the variables of this flow")
        end
      end

      it 're-raises a not found error for another model' do
        allow(item_consumer).to receive(:update).and_raise(ActiveRecord::RecordNotFound.new('gone', 'Project'))

        expect { response }.to raise_error(ActiveRecord::RecordNotFound)
      end

      it 're-raises a uniqueness error from another index' do
        allow(item_consumer).to receive(:update).and_raise(ActiveRecord::RecordNotUnique, 'index_other_table_on_key')

        expect { response }.to raise_error(ActiveRecord::RecordNotUnique)
      end

      context 'when the flow is enabled for a group' do
        let_it_be(:group_flow_item) { create(:ai_catalog_flow, :public, project: item_project) }
        let_it_be_with_reload(:item_consumer) do
          create(:ai_catalog_item_consumer, :parent_item_consumer, group: group, item: group_flow_item)
        end

        it 'refuses the variables, because no job receives them' do
          expect { response }.not_to change { item_consumer.variables.count }

          expect(response).to be_error
          expect(response.message).to include('Variables can only be set on a flow enabled in a project')
        end
      end

      context 'when the item is an external agent' do
        let_it_be(:external_agent_item) { create(:ai_catalog_third_party_flow, :public, project: item_project) }
        let_it_be_with_reload(:item_consumer) do
          create(:ai_catalog_item_consumer, project: flow_project, item: external_agent_item)
        end

        it 'refuses the variables, because its job would never receive them' do
          expect { response }.not_to change { item_consumer.variables.count }

          expect(response).to be_error
          expect(response.message).to contain_exactly('Variables can only be set on a flow')
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_flow_variables: false)
        end

        it 'says the feature is not available' do
          expect(response).to be_error
          expect(response.message).to include('Flow variables are not available')
        end
      end

      context 'when the flow runs only on GitLab-hosted runners' do
        let_it_be(:hosted_only_item) do
          create(:ai_catalog_flow, :public, project: item_project,
            foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.bl_security_experimental.reference)
        end

        let_it_be_with_reload(:item_consumer) do
          create(:ai_catalog_item_consumer, project: flow_project, item: hosted_only_item)
        end

        # The beta and license gates of this flow are tested in the policy spec.
        before do
          stub_ability(user, item_consumer, admin_ai_catalog_item_consumer: true)
        end

        it 'refuses the variables, because the job would never receive them' do
          expect { response }.not_to change { item_consumer.variables.count }

          expect(response).to be_error
          expect(response.message)
            .to contain_exactly('Variables cannot be set on a flow that runs only on GitLab-hosted runners')
        end
      end

      describe '#hosted_runner_only?' do
        def hosted_runner_only_for(reference)
          item = build(:ai_catalog_flow, foundational_flow_reference: reference)
          described_class.new(build(:ai_catalog_item_consumer, item: item), user, params).send(:hosted_runner_only?)
        end

        it 'is true for a flow that runs only GitLab-controlled code' do
          expect(hosted_runner_only_for(::Ai::Catalog::FoundationalFlow.bl_security_experimental.reference)).to be(true)
        end

        it 'is false for other foundational flows and custom flows' do
          expect(hosted_runner_only_for(::Ai::Catalog::FoundationalFlow.code_review_v1.reference)).to be(false)
          expect(hosted_runner_only_for(nil)).to be(false)
        end
      end
    end
  end
end
