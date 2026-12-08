# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Zoekt::RepoMarkedAsToDeleteEventWorker, :zoekt_settings_enabled, feature_category: :global_search do
  let(:event) { Search::Zoekt::RepoMarkedAsToDeleteEvent.new(data: data) }
  let_it_be_with_reload(:repos) { create_list(:zoekt_repository, 3, :orphaned) }
  let(:data) { {} }

  it_behaves_like 'subscribes to event'

  it 'has the `until_executed` deduplicate strategy' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
  end

  it_behaves_like 'an idempotent worker' do
    it 'creates a delete repo task for all repos in the list and will not reemit event' do
      expect(Search::Zoekt::Repository).to receive(:should_be_deleted).twice.and_call_original
      expect do
        consume_event(subscriber: described_class, event: event)
      end.to change { Search::Zoekt::Task.where(task_type: :delete_repo).size }.from(0).to(repos.size)
        .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
    end

    it 'processes in batches and reemits the event since there will be more repositories left to be process' do
      stub_const("#{described_class}::BATCH_SIZE", 2)
      expect(Search::Zoekt::Repository).to receive(:should_be_deleted).twice.and_call_original
      expect do
        consume_event(subscriber: described_class, event: event)
      end.to change { Search::Zoekt::Task.where(task_type: :delete_repo).size }.from(0).to(described_class::BATCH_SIZE)
        .and publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent).with(Hash.new({}))
    end

    context 'when every repository to delete already has a pending delete task' do
      before do
        repos.each { |repo| create(:zoekt_task, :pending, :delete_repo, zoekt_repository: repo) }
      end

      it 'does not create tasks and does not reemit event' do
        expect do
          consume_event(subscriber: described_class, event: event)
        end.to not_change { Search::Zoekt::Task.where(task_type: :delete_repo).size }
          .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
      end
    end

    context 'when the batch limit would select only repositories with a pending delete task' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
        repos.first(2).each { |repo| create(:zoekt_task, :pending, :delete_repo, zoekt_repository: repo) }
      end

      it 'creates a task for the repository without one' do
        consume_event(subscriber: described_class, event: event)

        expect(repos.last.tasks.delete_repo.pending.count).to eq(1)
      end
    end

    context 'when a node has reached the per-node limit of open delete tasks' do
      let_it_be(:full_node) { create(:zoekt_node) }
      let_it_be(:full_node_repo) do
        create(:zoekt_repository, :orphaned, zoekt_index: create(:zoekt_index, node: full_node))
      end

      before do
        stub_const("#{described_class}::PENDING_TASKS_PER_NODE_LIMIT", 2)
        create(:zoekt_task, :pending, :delete_repo, node: full_node)
        create(:zoekt_task, :processing, :delete_repo, node: full_node)
      end

      it 'creates tasks only for repositories on the other nodes' do
        consume_event(subscriber: described_class, event: event)

        expect(full_node_repo.tasks.delete_repo).to be_empty
        expect(repos.map { |repo| repo.tasks.delete_repo.count }).to all(eq(1))
      end

      it 'counts only pending and processing tasks toward the limit' do
        Search::Zoekt::Task.where(zoekt_node_id: full_node.id).update_all(state: :done)

        consume_event(subscriber: described_class, event: event)

        expect(full_node_repo.tasks.delete_repo.pending.count).to eq(1)
      end

      context 'when zoekt_prioritize_delete_tasks is disabled' do
        before do
          stub_feature_flags(zoekt_prioritize_delete_tasks: false)
        end

        it 'does not apply the per-node limit' do
          consume_event(subscriber: described_class, event: event)

          expect(full_node_repo.tasks.delete_repo.pending.count).to eq(1)
        end
      end
    end

    context 'when zoekt_prioritize_delete_tasks is disabled' do
      before do
        stub_feature_flags(zoekt_prioritize_delete_tasks: false)
      end

      context 'when preflight check fails due to too many pending tasks' do
        before do
          stub_const("#{described_class}::PENDING_TASKS_LIMIT", 2)
          create_list(:zoekt_task, 3, :pending, task_type: :delete_repo)
        end

        it 'does not create new tasks and does not reemit event' do
          expect(Search::Zoekt::Repository).not_to receive(:should_be_deleted)
          expect do
            consume_event(subscriber: described_class, event: event)
          end.to not_change(Search::Zoekt::Task.where(task_type: :delete_repo), :size)
            .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
        end
      end

      context 'when preflight check passes with pending tasks under limit' do
        before do
          stub_const("#{described_class}::PENDING_TASKS_LIMIT", 5)
          create_list(:zoekt_task, 2, :pending, task_type: :delete_repo)
        end

        it 'creates new tasks normally' do
          expect(Search::Zoekt::Repository).to receive(:should_be_deleted).twice.and_call_original
          expect do
            consume_event(subscriber: described_class, event: event)
          end.to change { Search::Zoekt::Task.where(task_type: :delete_repo).size }.from(2).to(2 + repos.size)
            .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
        end
      end

      context 'when preflight check passes with processing tasks under limit' do
        before do
          stub_const("#{described_class}::PENDING_TASKS_LIMIT", 5)
          create_list(:zoekt_task, 2, :processing, task_type: :delete_repo)
        end

        it 'creates new tasks normally' do
          expect(Search::Zoekt::Repository).to receive(:should_be_deleted).twice.and_call_original
          expect do
            consume_event(subscriber: described_class, event: event)
          end.to change { Search::Zoekt::Task.where(task_type: :delete_repo).size }.from(2).to(2 + repos.size)
            .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
        end
      end

      context 'when preflight check ignores completed tasks' do
        before do
          stub_const("#{described_class}::PENDING_TASKS_LIMIT", 2)
          create_list(:zoekt_task, 3, :done, task_type: :delete_repo)
          create(:zoekt_task, :pending, task_type: :delete_repo)
        end

        it 'creates new tasks as completed tasks are not counted' do
          expect(Search::Zoekt::Repository).to receive(:should_be_deleted).twice.and_call_original
          expect do
            consume_event(subscriber: described_class, event: event)
          end.to change { Search::Zoekt::Task.where(task_type: :delete_repo).size }.from(4).to(4 + repos.size)
            .and not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
        end
      end

      context 'when every repository to delete already has a pending delete task' do
        before do
          repos.each { |repo| create(:zoekt_task, :pending, :delete_repo, zoekt_repository: repo) }
        end

        it 'does not reemit event' do
          expect do
            consume_event(subscriber: described_class, event: event)
          end.to not_publish_event(Search::Zoekt::RepoMarkedAsToDeleteEvent)
        end
      end
    end
  end
end
