# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Elastic::ProcessInitialBookkeepingService, feature_category: :global_search do
  include EE::GeoHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:issue) { create(:issue) }

  describe '.backfill_projects!' do
    context 'when project is maintaining indexed associations' do
      using RSpec::Parameterized::TableSyntax

      where(:geo, :commit_indexing_expected) do
        :disabled             | true
        :primary              | true
        :secondary            | false
        :org_migration_target | false
      end

      with_them do
        before do
          case geo
          when :disabled
            # no-op
          when :org_migration_target
            node = stub_org_migration_target_cell
            node.update!(selective_sync_type: 'organizations')
            node.organizations << project.organization
          else
            public_send(:"stub_#{geo}_node")
          end

          allow(project).to receive(:maintaining_indexed_associations?).and_return(true)
        end

        it 'indexes itself and initiates wiki reindexing, commits reindexing when indexing is excepted' do
          expect(described_class).to receive(:track!).with(project)
          expect(described_class).to receive(:maintain_indexed_associations)
            .with(project, Elastic::ProcessInitialBookkeepingService::INDEXED_PROJECT_ASSOCIATIONS)
          expect(ElasticWikiIndexerWorker).to receive(:perform_async)
            .with(project.id, project.class.name, { 'force' => true })

          if commit_indexing_expected
            expect(Search::Elastic::CommitIndexerWorker).to receive(:perform_async)
              .with(project.id, { 'force' => true })
          else
            expect(Search::Elastic::CommitIndexerWorker).not_to receive(:perform_async)
          end

          described_class.backfill_projects!(project)
        end
      end
    end

    it 'raises an exception if non project is provided' do
      expect { described_class.backfill_projects!(issue) }.to raise_error(ArgumentError)
    end

    it 'uses a separate queue' do
      expect { described_class.backfill_projects!(project) }
        .not_to change { Elastic::ProcessBookkeepingService.queue_size }
    end

    context 'when project is not maintaining indexed associations' do
      before do
        allow(project).to receive(:maintaining_indexed_associations?).and_return(false)
      end

      it 'indexes itself and its snippets only' do
        snippet = create(:project_snippet, project: project)

        expect(described_class).to receive(:track!).with(project)
        expect(described_class).to receive(:track!).with(snippet)
        expect(Search::Elastic::CommitIndexerWorker).not_to receive(:perform_async)
        expect(ElasticWikiIndexerWorker).not_to receive(:perform_async)

        described_class.backfill_projects!(project)
      end
    end
  end

  describe '.backfill_namespaces!', :elastic_helpers, :clean_gitlab_redis_cache do
    let_it_be(:parent_group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: parent_group) }
    let_it_be(:sub_child_group) { create(:group, parent: sub_group) }
    let_it_be(:user_namespace) { create(:user_namespace) }
    let(:tracked) { [] }
    let(:namespaces) { [*parent_group.self_and_descendants, user_namespace] }

    subject(:backfill_namespaces) { described_class.backfill_namespaces!(*namespaces) }

    before do
      stub_ee_application_setting(elasticsearch_indexing: true)
      allow(Elastic::ProcessBookkeepingService).to receive(:maintain_indexed_namespace_associations!)
      allow(ElasticWikiIndexerWorker).to receive(:perform_in)
      allow(described_class).to receive(:track!) { |*groups| tracked.concat(groups) }
    end

    it 'queues the associations of every namespace' do
      backfill_namespaces

      expect(Elastic::ProcessBookkeepingService).to have_received(:maintain_indexed_namespace_associations!)
        .with(*namespaces)
    end

    it 'queues the wiki of every group' do
      backfill_namespaces

      [parent_group, sub_group, sub_child_group].each do |group|
        expect(ElasticWikiIndexerWorker).to have_received(:perform_in).with(
          elastic_wiki_indexer_worker_random_delay_range, group.id, group.class.name, { 'force' => true })
      end
      expect(ElasticWikiIndexerWorker).not_to have_received(:perform_in).with(anything, user_namespace.id, any_args)
    end

    context 'with limited indexing disabled' do
      before do
        stub_ee_application_setting(elasticsearch_limit_indexing: false)
      end

      it 'tracks the groups and not the user namespace' do
        backfill_namespaces

        expect(tracked).to contain_exactly(parent_group, sub_group, sub_child_group)
      end

      it 'preloads the root ancestor of each group' do
        backfill_namespaces

        tracked_group = tracked.find { |group| group.id == sub_child_group.id }

        expect { expect(tracked_group.root_ancestor).to eq(parent_group) }.not_to exceed_query_limit(0)
      end
    end

    context 'with limited indexing enabled' do
      before do
        stub_ee_application_setting(elasticsearch_limit_indexing: true)
      end

      context 'when the group is indexed' do
        before do
          create(:elasticsearch_indexed_namespace, namespace: parent_group)
        end

        it 'tracks the group and its descendants' do
          backfill_namespaces

          expect(tracked).to contain_exactly(parent_group, sub_group, sub_child_group)
        end
      end

      context 'when only a subgroup is indexed' do
        before do
          create(:elasticsearch_indexed_namespace, namespace: sub_group)
        end

        it 'tracks only the indexed subtree' do
          backfill_namespaces

          expect(tracked).to contain_exactly(sub_group, sub_child_group)
        end
      end

      context 'when no group is indexed' do
        it 'does not track any group' do
          backfill_namespaces

          expect(described_class).not_to have_received(:track!)
        end
      end
    end

    describe 'query count', :clean_gitlab_redis_shared_state do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:query_sub_group) { create(:group, parent: root_group) }

      before do
        allow(Elastic::ProcessBookkeepingService).to receive(:maintain_indexed_namespace_associations!)
          .and_call_original
        allow(ElasticAssociationIndexerWorker).to receive(:perform_async)
        allow(described_class).to receive(:track!).and_call_original
      end

      def perform_backfill
        described_class.backfill_namespaces!(*root_group.self_and_descendants)
      end

      def warm_enabled_cache
        Group.find_each(&:use_elasticsearch?)
      end

      shared_examples 'does not add queries per group' do
        it 'does not add queries per group' do
          warm_enabled_cache
          control = ActiveRecord::QueryRecorder.new(skip_cached: false) { perform_backfill }

          create_list(:group, 2, parent: tracked_group)
          create(:group, parent: create(:group, parent: tracked_group))
          create(:group, parent: root_group)
          warm_enabled_cache

          expect { perform_backfill }.not_to exceed_all_query_limit(control)
          expect(described_class).to have_received(:track!).at_least(:once)
        end
      end

      context 'with limited indexing disabled' do
        let(:tracked_group) { root_group }

        before do
          stub_ee_application_setting(elasticsearch_limit_indexing: false)
        end

        it_behaves_like 'does not add queries per group'
      end

      context 'with limited indexing enabled' do
        before do
          stub_ee_application_setting(elasticsearch_limit_indexing: true)
        end

        context 'when the root group is indexed' do
          let(:tracked_group) { root_group }

          before do
            create(:elasticsearch_indexed_namespace, namespace: root_group)
          end

          it_behaves_like 'does not add queries per group'
        end

        context 'when only a subgroup under a root group that is not indexed is indexed' do
          let(:tracked_group) { query_sub_group }

          before do
            create(:elasticsearch_indexed_namespace, namespace: query_sub_group)
          end

          it_behaves_like 'does not add queries per group'

          it 'looks up each group in elasticsearch_indexed_namespaces once with a cold cache' do
            create_list(:group, 2, parent: query_sub_group)
            Search::Elastic::ElasticsearchEnabledCache.delete(:namespace)

            recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) { perform_backfill }
            lookups = recorder.log.count { |sql| sql.include?('FROM "elasticsearch_indexed_namespaces"') }

            expect(lookups).to eq(root_group.self_and_descendants.count)
          end
        end
      end
    end
  end

  describe '#execute', :clean_gitlab_redis_shared_state do
    let(:refs) { [Search::Elastic::DocumentReference.build(project)] }

    it 'increments the custom indexing sli apdex' do
      described_class.track!(*refs)

      expect(Gitlab::Metrics::GlobalSearchIndexingSlis).to receive(:record_bytes_per_second_apdex)
        .with(
          throughput: a_kind_of(Numeric),
          target: Gitlab::Metrics::GlobalSearchIndexingSlis::INITIAL_INDEXED_BYTES_PER_SECOND_TARGET
        )

      described_class.new.execute
    end
  end
end
