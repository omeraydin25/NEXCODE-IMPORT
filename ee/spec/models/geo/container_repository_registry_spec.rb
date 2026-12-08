# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::ContainerRepositoryRegistry, :geo, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  it_behaves_like 'a BulkInsertSafe model', described_class do
    let(:valid_items_for_bulk_insertion) { build_list(:geo_container_repository_registry, 10, :with_repository_id, created_at: Time.zone.now) }
    let(:invalid_items_for_bulk_insertion) { [] } # class does not have any validations defined
  end

  describe 'relationships' do
    it { is_expected.to belong_to(:container_repository) }
  end

  describe '#state' do
    using RSpec::Parameterized::TableSyntax

    let(:registry) { create(:geo_container_repository_registry) }

    where(:state, :state_method) do
      '0' | 'pending?'
      '1' | 'started?'
      '2' | 'synced?'
      '3' | 'failed?'
      'pending' | 'pending?'
      'started' | 'started?'
      'synced' | 'synced?'
      'failed' | 'failed?'
    end

    with_them do
      it 'makes the matching state predicate return true' do
        registry.update_attribute(:state, state)

        expect(registry.public_send(state_method)).to be_truthy
      end
    end

    it 'returns an unrecognized value unchanged' do
      registry.update_attribute(:state, 'unknown')

      expect(registry.state).to eq('unknown')
    end
  end

  describe '.find_registry_differences' do
    let_it_be(:secondary, freeze: true) { create(:geo_node) }
    let_it_be_with_reload(:synced_group) { create(:group) }
    let_it_be(:nested_group, freeze: true) { create(:group, parent: synced_group) }
    let_it_be(:project_synced_group, freeze: true) { create(:project, group: synced_group) }
    let_it_be(:project_nested_group, freeze: true) { create(:project, group: nested_group) }
    let_it_be(:project_broken_storage, freeze: true) { create(:project, :broken_storage) }
    let_it_be(:container_repository_1, freeze: true) { create(:container_repository, project: project_synced_group) }
    let_it_be(:container_repository_2, freeze: true) { create(:container_repository, project: project_nested_group) }
    let_it_be(:container_repository_3, freeze: true) { create(:container_repository) }
    let_it_be(:container_repository_4, freeze: true) { create(:container_repository) }
    let_it_be(:container_repository_5, freeze: true) { create(:container_repository, project: project_broken_storage) }
    let_it_be(:container_repository_6, freeze: true) { create(:container_repository, project: project_broken_storage) }

    before do
      stub_current_geo_node(secondary)
      stub_registry_replication_config(enabled: true)
      stub_container_registry_config(enabled: true)
    end

    context 'untracked IDs' do
      before do
        create(:geo_container_repository_registry, container_repository_id: container_repository_1.id)
        create(:geo_container_repository_registry, :failed, container_repository_id: container_repository_3.id)
        create(:geo_container_repository_registry, container_repository_id: container_repository_5.id)
      end

      it 'includes container registries IDs without an entry on the tracking database' do
        range = ContainerRepository.minimum(:id)..ContainerRepository.maximum(:id)

        untracked_ids, _ = described_class.find_registry_differences(range)

        expect(untracked_ids).to match_array([container_repository_2.id, container_repository_4.id, container_repository_6.id])
      end

      it 'excludes container registries outside the ID range' do
        untracked_ids, _ = described_class.find_registry_differences(container_repository_4.id..container_repository_6.id)

        expect(untracked_ids).to match_array([container_repository_4.id, container_repository_6.id])
      end

      context 'with selective sync by namespace' do
        let(:secondary) { create(:geo_node, selective_sync_type: 'namespaces', namespaces: [synced_group]) }

        it 'excludes container_registry IDs that projects are not in the selected namespaces' do
          range = ContainerRepository.minimum(:id)..ContainerRepository.maximum(:id)

          untracked_ids, _ = described_class.find_registry_differences(range)

          expect(untracked_ids).to match_array([container_repository_2.id])
        end
      end

      context 'with selective sync by shard' do
        let(:secondary) { create(:geo_node, selective_sync_type: 'shards', selective_sync_shards: ['broken']) }

        it 'excludes container_registry IDs that projects are not in the selected shards' do
          range = ContainerRepository.minimum(:id)..ContainerRepository.maximum(:id)

          untracked_ids, _ = described_class.find_registry_differences(range)

          expect(untracked_ids).to match_array([container_repository_6.id])
        end
      end
    end

    context 'unused tracked IDs' do
      context 'with an orphaned registry' do
        let!(:orphaned) { create(:geo_container_repository_registry, container_repository_id: container_repository_1.id) }

        before do
          container_repository_1.delete
        end

        it 'includes tracked IDs that do not exist in the model table' do
          range = container_repository_1.id..container_repository_1.id

          _, unused_tracked_ids = described_class.find_registry_differences(range)

          expect(unused_tracked_ids).to match_array([container_repository_1.id])
        end

        it 'excludes IDs outside the ID range' do
          range = (container_repository_1.id + 1)..ContainerRepository.maximum(:id)

          _, unused_tracked_ids = described_class.find_registry_differences(range)

          expect(unused_tracked_ids).to be_empty
        end
      end

      context 'with selective sync by namespace' do
        let(:secondary) { create(:geo_node, selective_sync_type: 'namespaces', namespaces: [synced_group]) }

        context 'with a tracked container_registry' do
          context 'excluded from selective sync' do
            let!(:registry_entry) { create(:geo_container_repository_registry, container_repository_id: container_repository_3.id) }

            it 'includes tracked container_registry IDs that exist but are not in a selectively synced project' do
              range = container_repository_3.id..container_repository_3.id

              _, unused_tracked_ids = described_class.find_registry_differences(range)

              expect(unused_tracked_ids).to match_array([container_repository_3.id])
            end
          end

          context 'included in selective sync' do
            let!(:registry_entry) { create(:geo_container_repository_registry, container_repository_id: container_repository_1.id) }

            it 'excludes tracked container_registry IDs that are in selectively synced projects' do
              range = container_repository_1.id..container_repository_1.id

              _, unused_tracked_ids = described_class.find_registry_differences(range)

              expect(unused_tracked_ids).to be_empty
            end
          end
        end
      end

      context 'with selective sync by shard' do
        let(:secondary) { create(:geo_node, selective_sync_type: 'shards', selective_sync_shards: ['broken']) }

        context 'with a tracked container_registry' do
          let!(:registry_entry) { create(:geo_container_repository_registry, container_repository_id: container_repository_1.id) }

          context 'excluded from selective sync' do
            it 'includes tracked container_registry IDs that exist but are not in a selectively synced project' do
              range = container_repository_1.id..container_repository_1.id

              _, unused_tracked_ids = described_class.find_registry_differences(range)

              expect(unused_tracked_ids).to match_array([container_repository_1.id])
            end
          end

          context 'included in selective sync' do
            let!(:registry_entry) { create(:geo_container_repository_registry, container_repository_id: container_repository_5.id) }

            it 'excludes tracked container_registry IDs that are in selectively synced projects' do
              range = container_repository_5.id..container_repository_5.id

              _, unused_tracked_ids = described_class.find_registry_differences(range)

              expect(unused_tracked_ids).to be_empty
            end
          end
        end
      end
    end
  end

  describe '.raw_state_values' do
    using RSpec::Parameterized::TableSyntax

    where(:state, :raw_values) do
      :pending | %w[0 pending]
      :started | %w[1 started]
      :synced  | %w[2 synced]
      :failed  | %w[3 failed]
    end

    with_them do
      it 'returns the legacy and current raw state column values' do
        expect(described_class.raw_state_values(state)).to eq(raw_values)
      end
    end
  end

  describe 'Geo::ContainerRepositoryReplicator.registry_counts' do
    before do
      stub_batch_counter_transaction_open_check
      allow(Geo::ContainerRepositoryReplicator).to receive(:verification_enabled?).and_return(true)

      # Legacy rows hold string states, or nil, in the state column.
      [['synced', 2], ['2', 2], ['failed', 3], ['3', 3], [nil, 3]].each do |raw_state, verification_state|
        registry = create(:geo_container_repository_registry)
        registry.update_columns(state: raw_state, verification_state: verification_state)
      end
    end

    it 'counts legacy string states as synced and failed' do
      expect(Geo::ContainerRepositoryReplicator.registry_counts).to eq(
        registry_count: 5,
        synced_count: 2,
        failed_count: 2,
        verified_count: 2,
        verification_failed_count: 0,
        verification_total_count: 2
      )
    end
  end

  describe '#mark_failed_atomically' do
    let(:error) { StandardError.new('connection refused') }

    context 'when the registry is started' do
      let(:registry) { create(:geo_container_repository_registry, :started) }

      it 'marks the registry as failed with the failure fields' do
        freeze_time do
          allow(registry).to receive(:next_retry_time).with(1, nil).and_return(1.minute.from_now)

          expect(registry.mark_failed_atomically(message: 'Sync failed', error: error)).to be(true)

          expect(registry.reload).to have_attributes(
            failed?: true,
            last_sync_failure: 'Sync failed: connection refused',
            retry_count: 1,
            retry_at: 1.minute.from_now
          )
        end
      end

      it 'logs the state transition' do
        expect(registry).to receive(:log_warning).with(
          "Sync state transition",
          { registry_id: registry.id, model_record_id: registry.container_repository_id, from: 'started', to: 'failed' }
        )

        registry.mark_failed_atomically(message: 'Sync failed', error: error)
      end

      it 'does not update other started registries' do
        other_registry = create(:geo_container_repository_registry, :started)

        registry.mark_failed_atomically(message: 'Sync failed', error: error)

        expect(other_registry.reload.started?).to be(true)
      end

      it 'truncates the failure message to 255 characters' do
        registry.mark_failed_atomically(message: 'a' * 300)

        expect(registry.reload.last_sync_failure.length).to eq(255)
      end
    end

    context 'when the registry was set to pending during the sync' do
      let(:registry) { create(:geo_container_repository_registry, :started) }

      it 'leaves the registry pending' do
        described_class.find(registry.id).pending!

        expect(registry).not_to receive(:log_warning)
        expect(registry.mark_failed_atomically(message: 'Sync failed', error: error)).to be(false)

        expect(registry.reload).to have_attributes(pending?: true, last_sync_failure: nil, retry_count: 0)
      end
    end
  end

  describe '.replication_enabled?' do
    it 'returns true when registry replication is enabled' do
      stub_geo_setting(registry_replication: { enabled: true })
      stub_container_registry_config(enabled: true)
      expect(described_class.replication_enabled?).to be_truthy
    end

    it 'returns false when registry replication is disabled' do
      stub_geo_setting(registry_replication: { enabled: false })

      expect(described_class.replication_enabled?).to be_falsey
    end
  end

  context 'with the Geo framework' do
    let_it_be(:registry, freeze: true) { build(:geo_container_repository_registry) }

    specify 'factory is valid' do
      expect(registry).to be_valid
    end

    include_examples 'a Geo framework registry'
    include_examples 'a Geo searchable registry'
  end
end
