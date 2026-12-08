# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Search::Zoekt::ProjectTransferWorker, feature_category: :global_search do
  let_it_be(:namespace) { create(:group) }
  let_it_be(:old_namespace) { create(:group) }
  # create project in indexed_namespace to emulate the successful project transfer
  # which would have occurred prior to this worker being invoked
  let_it_be(:project) { create(:project, namespace: namespace) }

  subject(:worker) { described_class.new }

  include_examples 'an idempotent worker' do
    let(:job_args) { [project.id, namespace.id] }

    describe '#perform' do
      before do
        allow(::Search::Zoekt).to receive(:index?).with(old_namespace).and_return(namespace_zoekt_enabled)
        allow(::Search::Zoekt).to receive(:index?).with(project).and_return(project_zoekt_enabled)
      end

      context 'when zoekt is enabled', :zoekt_settings_enabled do
        context 'when moving the project from a non-indexed namespace to an indexed namespace' do
          let(:namespace_zoekt_enabled) { false }
          let(:project_zoekt_enabled) { true }

          it 'schedules the project to be indexed and does not delete the project' do
            expect(::Search::Zoekt).not_to receive(:delete_async)
            expect(::Search::Zoekt).to receive(:index_async).with(project.id).once
            worker.perform(project.id, old_namespace.id)
          end

          it 'schedules the index in the organization context of the project' do
            expect(::Search::Zoekt).to receive(:index_async).with(project.id) do
              expect(Gitlab::ApplicationContext.current).to include(
                'meta.project' => project.full_path,
                'meta.organization_id' => project.organization_id
              )
            end

            worker.perform(project.id, old_namespace.id)
          end
        end

        context 'when moving the project from an indexed namespace to a non-indexed namespace' do
          let(:namespace_zoekt_enabled) { true }
          let(:project_zoekt_enabled) { false }

          it 'schedules the project to be deleted and does not index anything' do
            expect(::Search::Zoekt).to receive(:delete_async).with(project.id, root_namespace_id: old_namespace.id).once
            expect(::Search::Zoekt).not_to receive(:index_async)
            worker.perform(project.id, old_namespace.id)
          end

          it 'schedules the deletion in the organization context of the project' do
            expect(::Search::Zoekt).to receive(:delete_async).with(project.id, root_namespace_id: old_namespace.id) do
              expect(Gitlab::ApplicationContext.current).to include(
                'meta.project' => project.full_path,
                'meta.organization_id' => project.organization_id
              )
            end

            worker.perform(project.id, old_namespace.id)
          end
        end

        context 'when moving the project within the same top-level group' do
          let_it_be(:root_group) { create(:group) }
          let_it_be(:old_namespace) { create(:group, parent: root_group) }
          let_it_be(:namespace) { create(:group, parent: root_group) }
          let_it_be(:project) { create(:project, namespace: namespace) }
          let(:namespace_zoekt_enabled) { true }
          let(:project_zoekt_enabled) { true }

          it 'schedules the project to be indexed and does not delete the project' do
            expect(::Search::Zoekt).not_to receive(:delete_async)
            expect(::Search::Zoekt).to receive(:index_async).with(project.id).once
            worker.perform(project.id, old_namespace.id)
          end

          context 'with an existing Zoekt repository', :sidekiq_inline do
            let_it_be(:node) { create(:zoekt_node, :enough_free_space) }
            let_it_be(:zoekt_enabled_namespace) { create(:zoekt_enabled_namespace, namespace: root_group) }
            let_it_be(:zoekt_index) do
              create(:zoekt_index, zoekt_enabled_namespace: zoekt_enabled_namespace, node: node)
            end

            let_it_be(:zoekt_repository) do
              create(:zoekt_repository, :ready, project: project, zoekt_index: zoekt_index)
            end

            before do
              stub_ee_application_setting(zoekt_force_reindexing_percentage: 0)
            end

            it 'queues only an index task for the repository' do
              worker.perform(project.id, old_namespace.id)

              expect(zoekt_repository.tasks.pluck(:task_type)).to contain_exactly('index_repo')
            end
          end
        end
      end

      context 'when application_setting zoekt_indexing_enabled is disabled' do
        let(:namespace_zoekt_enabled) { false }
        let(:project_zoekt_enabled) { true }

        before do
          stub_ee_application_setting(zoekt_indexing_enabled: false)
        end

        it 'does nothing' do
          expect(::Search::Zoekt).not_to receive(:delete_async)
          expect(::Search::Zoekt).not_to receive(:index_async)
          worker.perform(project.id, old_namespace.id)
        end
      end
    end
  end
end
