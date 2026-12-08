# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker, feature_category: :ai_abstraction_layer do
  include ExclusiveLeaseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:subgroup, freeze: false) { create(:group, parent: group) }
  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:subgroup_project, freeze: false) { create(:project, group: subgroup) }

  subject(:worker) { described_class.new }

  describe '#perform' do
    let(:seed_service) { instance_double(Ai::Catalog::Flows::SeedFoundationalFlowsService) }
    let(:sync_service) { instance_double(Ai::Catalog::Flows::SyncFoundationalFlowsService) }
    let(:batch_sync_service) { instance_double(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService) }
    let(:sync_failures) { [] }
    let(:sync_result) { ServiceResponse.success(payload: { successful_count: 0, failures: sync_failures }) }

    before do
      allow(Ai::Catalog::Flows::SeedFoundationalFlowsService).to receive(:new).and_return(seed_service)
      allow(seed_service).to receive(:execute)

      allow(Ai::Catalog::Flows::SyncFoundationalFlowsService).to receive(:new).and_return(sync_service)
      allow(sync_service).to receive(:execute).and_return(sync_result)

      allow(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService).to receive(:new).and_return(batch_sync_service)
      allow(batch_sync_service).to receive(:execute)
    end

    it 'seeds foundational flows' do
      expect(Ai::Catalog::Flows::SeedFoundationalFlowsService)
        .to receive(:new).with(no_args).and_return(seed_service)
      expect(seed_service).to receive(:execute)

      worker.perform(group.id, user.id, nil)
    end

    it 'syncs the parent group' do
      expect(Ai::Catalog::Flows::SyncFoundationalFlowsService)
        .to receive(:new).with(group, current_user: user)
                         .and_return(sync_service)
      expect(sync_service).to receive(:execute)

      worker.send(:sync_groups, group, user)
    end

    context 'when user_id is not provided' do
      it 'passes nil as current_user to the services' do
        expect(Ai::Catalog::Flows::SeedFoundationalFlowsService)
          .to receive(:new).with(no_args).and_return(seed_service)

        expect(Ai::Catalog::Flows::SyncFoundationalFlowsService)
          .to receive(:new).with(group, current_user: nil)
                           .and_return(sync_service)

        worker.perform(group.id, nil, nil)
      end
    end

    context 'when user does not exist' do
      it 'passes nil as current_user to the services' do
        expect(Ai::Catalog::Flows::SeedFoundationalFlowsService)
          .to receive(:new).with(no_args).and_return(seed_service)

        expect(Ai::Catalog::Flows::SyncFoundationalFlowsService)
          .to receive(:new).with(group, current_user: nil)
                           .and_return(sync_service)

        worker.perform(group.id, non_existing_record_id, nil)
      end
    end

    context 'when group does not exist' do
      it 'does not call any service' do
        expect(Ai::Catalog::Flows::SeedFoundationalFlowsService).not_to receive(:new)
        expect(Ai::Catalog::Flows::SyncFoundationalFlowsService).not_to receive(:new)

        worker.perform(non_existing_record_id, user.id)
        worker.perform(non_existing_record_id, user.id, nil)
      end
    end

    context 'when the group sync is rate limited' do
      let(:sync_failures) { [{ catalog_item_id: 1, reason: :rate_limited }] }
      let(:retry_lease_key) { "ai_catalog_cascade_sync_foundational_flows:rate_limited_retry:#{group.id}" }

      before do
        stub_exclusive_lease(retry_lease_key, timeout: described_class::RATE_LIMITED_RETRY_LEASE_TIMEOUT)
      end

      it 'syncs the group again after the retry delay' do
        expect(described_class).to receive(:perform_in)
          .with(described_class::RATE_LIMITED_RETRY_DELAY, group.id, user.id)

        worker.perform(group.id, user.id, nil)
      end

      context 'when a retry is already scheduled for the group' do
        before do
          stub_exclusive_lease_taken(retry_lease_key, timeout: described_class::RATE_LIMITED_RETRY_LEASE_TIMEOUT)
        end

        it 'does not schedule another retry' do
          expect(described_class).not_to receive(:perform_in)

          worker.perform(group.id, user.id, nil)
        end
      end
    end

    context 'when the group sync fails for another reason' do
      let(:sync_failures) { [{ catalog_item_id: 1, reason: :consumer_creation_failed }] }

      it 'does not schedule a retry' do
        expect(described_class).not_to receive(:perform_in)

        worker.perform(group.id, user.id, nil)
      end
    end

    context 'when group has enabled flows with parent consumers' do
      let_it_be(:catalog_item) { create(:ai_catalog_item, :flow, :with_foundational_flow_reference) }
      let_it_be(:service_account) { create(:user, :service_account, provisioned_by_group: group) }
      let_it_be(:parent_consumer) do
        create(:ai_catalog_item_consumer, group: group, item: catalog_item, service_account: service_account)
      end

      before do
        create(:ai_catalog_enabled_foundational_flow, namespace: group, catalog_item: catalog_item)
        group.namespace_settings.update!(duo_foundational_flows_enabled: true)
        allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
      end

      it 'calls SyncBatchFoundationalFlowsService for project batches' do
        expect(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService)
          .to receive(:new).at_least(:once).and_return(batch_sync_service)
        expect(batch_sync_service).to receive(:execute).at_least(:once)

        worker.perform(group.id, user.id, nil)
      end

      it 'checks availability once, for the root group' do
        expect(Gitlab::Llm::StageCheck).to receive(:available?).with(group, :foundational_flows).once.and_return(true)

        worker.perform(subgroup.id, user.id, nil)
      end

      it 'adds only the settings reads for each project' do
        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { worker.perform(group.id, user.id, nil) }

        added_projects = create_list(:project, 2, group: subgroup)

        # Each of the three settings can look up a lock and an inherited value on the ancestor groups.
        expect { worker.perform(group.id, user.id, nil) }
          .not_to exceed_all_query_limit(control).with_threshold(6 * added_projects.size)
      end

      it 'does not call SyncFoundationalFlowsService for individual projects' do
        expect(Ai::Catalog::Flows::SyncFoundationalFlowsService)
          .to receive(:new).with(group, current_user: user).and_return(sync_service)
        expect(Ai::Catalog::Flows::SyncFoundationalFlowsService)
          .not_to receive(:new).with(kind_of(Project), any_args)

        worker.perform(group.id, user.id, nil)
      end

      context 'when cascading from a subgroup' do
        before do
          subgroup.namespace_settings.update!(duo_foundational_flows_enabled: true)
          subgroup_project.project_setting.update!(duo_foundational_flows_enabled: true)
        end

        it 'uses parent consumers from the root ancestor' do
          expect(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService)
            .to receive(:new).with(
              include(subgroup_project),
              parent_consumers: { catalog_item.id => parent_consumer },
              catalog_items: kind_of(Hash),
              flow_triggers_by_item: kind_of(Hash),
              current_user: user
            ).and_return(batch_sync_service)
          expect(batch_sync_service).to receive(:execute)

          worker.perform(subgroup.id, user.id, nil)
        end
      end

      context 'when foundational flows are disabled on a project' do
        let_it_be(:project_consumer) do
          create(:ai_catalog_item_consumer, project: project, item: catalog_item,
            parent_item_consumer: parent_consumer)
        end

        before do
          project.reload.project_setting.update!(duo_foundational_flows_enabled: false)
        end

        it 'removes foundational flow consumers from the disabled project' do
          expect { worker.perform(group.id, user.id, nil) }
            .to change { Ai::Catalog::ItemConsumer.where(project: project).count }.from(1).to(0)
        end

        it 'does not pass the disabled project to SyncBatchFoundationalFlowsService' do
          expect(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService)
            .to receive(:new).with(exclude(project), any_args).at_least(:once).and_return(batch_sync_service)

          worker.perform(group.id, user.id, nil)
        end
      end

      context 'when foundational flows are unavailable' do
        let_it_be(:project_consumer) do
          create(:ai_catalog_item_consumer, project: project, item: catalog_item,
            parent_item_consumer: parent_consumer)
        end

        before do
          project.reload.project_setting.update!(duo_foundational_flows_enabled: true)
          allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(false)
        end

        it 'neither syncs nor removes the project' do
          expect(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService)
            .to receive(:new).with(exclude(project), any_args).at_least(:once).and_return(batch_sync_service)

          expect { worker.perform(group.id, user.id, nil) }
            .not_to change { Ai::Catalog::ItemConsumer.where(project: project).count }
        end
      end
    end

    # Runs the real batch sync and removal, without stubs.
    context 'with subgroups that have different Duo and foundational flows settings' do
      let_it_be(:root, freeze: false) { create(:group) }
      let_it_be(:catalog_item) do
        create(:ai_catalog_item, :flow, :with_foundational_flow_reference, organization: root.organization)
      end

      let_it_be(:service_account) { create(:user, :service_account, provisioned_by_group: root) }
      let_it_be(:parent_consumer) do
        create(:ai_catalog_item_consumer, group: root, item: catalog_item, service_account: service_account)
      end

      let_it_be(:duo_off_flows_off, freeze: false) { create(:project, group: create(:group, parent: root)) }
      let_it_be(:duo_off_flows_on, freeze: false) { create(:project, group: create(:group, parent: root)) }
      let_it_be(:duo_on_flows_off, freeze: false) { create(:project, group: create(:group, parent: root)) }
      let_it_be(:duo_on_flows_on, freeze: false) { create(:project, group: create(:group, parent: root)) }
      let_it_be(:duo_locked_off_flows_on, freeze: false) { create(:project, group: create(:group, parent: root)) }
      let_it_be(:flow_execution_off, freeze: false) { create(:project, group: create(:group, parent: root)) }

      let(:service_account_project_ids) { ProjectMember.where(user_id: service_account.id).pluck(:source_id) }
      let(:consumer_project_ids) { Ai::Catalog::ItemConsumer.where(parent_item_consumer: parent_consumer).pluck(:project_id) }

      before do
        allow(sync_service).to receive(:execute).and_return(sync_result)
        allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
        allow(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService).to receive(:new).and_call_original

        create(:ai_catalog_enabled_foundational_flow, namespace: root, catalog_item: catalog_item)
        root.namespace_settings.update!(duo_foundational_flows_enabled: true)

        configure(duo_off_flows_off, duo: false, flows: false)
        configure(duo_off_flows_on, duo: false, flows: true)
        configure(duo_on_flows_off, duo: true, flows: false)
        configure(duo_on_flows_on, duo: true, flows: true)
        configure(duo_locked_off_flows_on, duo: true, flows: true)
        duo_locked_off_flows_on.group.reload.namespace_settings.update!(duo_features_enabled: false,
          lock_duo_features_enabled: true)
        configure(flow_execution_off, duo: true, flows: true)
        flow_execution_off.project_setting.update!(duo_remote_flows_enabled: false)
      end

      def configure(project, duo:, flows:)
        project.reload.project_setting.update!(duo_features_enabled: duo, duo_foundational_flows_enabled: flows)
      end

      it 'only adds the service account and consumer to the project with every setting on' do
        worker.perform(root.id, user.id, nil)

        expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id)
        expect(consumer_project_ids).to contain_exactly(duo_on_flows_on.id)
      end

      context 'when projects that are not allowed foundational flows already have them' do
        before do
          [duo_off_flows_off, duo_off_flows_on, duo_on_flows_off, duo_locked_off_flows_on,
            flow_execution_off].each do |project|
            create(:ai_catalog_item_consumer, project: project, item: catalog_item,
              parent_item_consumer: parent_consumer)
            project.add_developer(service_account)
          end
        end

        it 'removes their consumers and service account memberships' do
          worker.perform(root.id, user.id, nil)

          expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id)
          expect(consumer_project_ids).to contain_exactly(duo_on_flows_on.id)
        end

        it "looks up the root group's service accounts once across batches", :aggregate_failures do
          stub_const("#{described_class}::BATCH_SIZE", 2)

          expect(Ai::Catalog::ItemConsumer)
            .to receive(:group_consumer_service_account_ids).with(root, anything).once.and_call_original
          expect(Ai::Catalog::Flows::RemoveProjectFoundationalFlowsService)
            .to receive(:new).at_least(:twice).and_call_original

          worker.perform(root.id, user.id, nil)

          expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id)
        end

        it 'keeps memberships that another consumer still needs' do
          allow(Ai::Catalog::ItemConsumer).to receive(:service_account_needed_for_project?).and_call_original
          allow(Ai::Catalog::ItemConsumer).to receive(:service_account_needed_for_project?)
            .with(service_account.id, duo_off_flows_on.id).and_return(true)

          worker.perform(root.id, user.id, nil)

          expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id, duo_off_flows_on.id)
        end

        shared_examples 'removes from disabled projects without adding' do
          it 'removes their consumers and memberships, and adds nothing', :aggregate_failures do
            expect(Ai::Catalog::Flows::SyncBatchFoundationalFlowsService).not_to receive(:new)

            worker.perform(root.id, user_id, nil)

            expect(service_account_project_ids).to be_empty
            expect(consumer_project_ids).to be_empty
          end
        end

        context 'without a user' do
          let(:user_id) { nil }

          it_behaves_like 'removes from disabled projects without adding'
        end

        context 'when the user no longer exists' do
          let(:user_id) { non_existing_record_id }

          it_behaves_like 'removes from disabled projects without adding'
        end
      end

      context 'when a disabled project has a membership but no consumer' do
        before_all do
          duo_off_flows_on.add_developer(service_account)
        end

        it 'removes the membership' do
          worker.perform(root.id, user.id, nil)

          expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id)
        end
      end

      context 'when Duo is turned back on for a project' do
        it 'adds the service account and consumer on the next sync' do
          worker.perform(root.id, user.id, nil)
          configure(duo_off_flows_on, duo: true, flows: true)

          worker.perform(root.id, user.id, nil)

          expect(service_account_project_ids).to contain_exactly(duo_on_flows_on.id, duo_off_flows_on.id)
        end
      end
    end
  end

  describe 'worker attributes' do
    it 'has the correct feature category' do
      expect(described_class.get_feature_category).to eq(:ai_abstraction_layer)
    end

    it 'has the correct urgency' do
      expect(described_class.get_urgency).to eq(:low)
    end

    it 'is idempotent' do
      expect(described_class.idempotent?).to be(true)
    end

    it 'has external dependencies' do
      expect(described_class.worker_has_external_dependencies?).to be(true)
    end

    it 'has a concurrency limit' do
      expect(described_class.get_concurrency_limit).to eq(10)
    end

    it 'deduplicates until executed and reschedules once' do
      expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
      expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
    end
  end

  describe '.idempotency_arguments' do
    it 'ignores the flow references' do
      expect(described_class.idempotency_arguments([group.id, user.id, ['code_review/v1']]))
        .to eq(described_class.idempotency_arguments([group.id, user.id, nil]))
    end

    it 'keeps the group and user in the key' do
      key = described_class.idempotency_arguments([group.id, user.id, nil])

      expect(key).to eq([group.id, user.id])
      expect(described_class.idempotency_arguments([subgroup.id, user.id, nil])).not_to eq(key)
      expect(described_class.idempotency_arguments([group.id, nil, nil])).not_to eq(key)
    end
  end
end
