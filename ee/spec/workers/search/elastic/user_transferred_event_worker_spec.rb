# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Elastic::UserTransferredEventWorker, feature_category: :global_search do
  let(:event) do
    ::Organizations::UserTransferredEvent.build(
      user_ids: user_ids, old_organization: old_organization, new_organization: new_organization
    )
  end

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
  end

  it_behaves_like 'subscribes to event' do
    let_it_be(:old_organization) { create(:organization) }
    let_it_be(:new_organization) { create(:organization) }
    let(:user_ids) { [non_existing_record_id] }
  end

  it 'has until_executed deduplication strategy and if_deduplicated: :reschedule_once as options' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
    expect(described_class.get_deduplication_options).to include({ if_deduplicated: :reschedule_once })
  end

  context 'when elasticsearch indexing is disabled' do
    let_it_be(:old_organization) { create(:organization) }
    let_it_be(:new_organization) { create(:organization) }
    let_it_be(:user) { create(:user) }
    let(:user_ids) { [user.id] }

    before do
      stub_ee_application_setting(elasticsearch_indexing: false)
    end

    it 'does nothing' do
      expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

      consume_event(subscriber: described_class, event: event)
    end
  end

  context 'when the event carries no users' do
    let_it_be(:old_organization) { create(:organization) }
    let_it_be(:new_organization) { create(:organization) }
    let(:user_ids) { [] }

    it 'does nothing' do
      expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

      consume_event(subscriber: described_class, event: event)
    end
  end

  it_behaves_like 'an idempotent worker' do
    let_it_be(:old_organization) { create(:organization) }
    let_it_be(:new_organization) { create(:organization) }
    let_it_be(:user) { create(:user, :with_namespace, organization: new_organization) }
    # A project must share its namespace's organization, so both are created in it.
    let_it_be(:personal_project) do
      create(:project, namespace: user.namespace, organization: new_organization)
    end

    let_it_be(:other_user) { create(:user, :with_namespace, organization: old_organization) }
    let_it_be(:other_project) do
      create(:project, namespace: other_user.namespace, organization: old_organization)
    end

    let_it_be(:personal_snippet) { create(:personal_snippet, author: user) }
    let_it_be(:other_snippet) { create(:personal_snippet, author: other_user) }

    let(:user_ids) { [user.id] }

    def tracked_records
      records = []
      allow(::Elastic::ProcessBookkeepingService).to receive(:track!) { |*args| records.concat(args) }

      consume_event(subscriber: described_class, event: event)

      records
    end

    it 'tracks the transferred users for re-indexing' do
      expect(tracked_records).to include(user)
    end

    it 'tracks the personal projects that moved with the users' do
      expect(tracked_records).to include(personal_project)
    end

    # Snippets are indexed on their own, so the project associations never reach them.
    it 'tracks the personal snippets that moved with the users' do
      expect(tracked_records).to include(personal_snippet)
    end

    it 'leaves users, projects and snippets outside the event alone' do
      records = tracked_records

      expect(records).not_to include(other_user, other_project, other_snippet)
    end

    context 'when the users have since moved to another organization' do
      let(:event) do
        ::Organizations::UserTransferredEvent.build(
          user_ids: user_ids, old_organization: new_organization, new_organization: old_organization
        )
      end

      it 'tracks nothing, since the latest event re-indexes them' do
        allow(::Search::Elastic::CommitIndexerWorker).to receive(:perform_async)

        expect(tracked_records).to be_empty
        expect(::Search::Elastic::CommitIndexerWorker).not_to have_received(:perform_async)
      end
    end

    it 'enqueues the project-owned associations that carry organization fields' do
      allow(ElasticAssociationIndexerWorker).to receive(:perform_async)

      consume_event(subscriber: described_class, event: event)

      expect(ElasticAssociationIndexerWorker).to have_received(:perform_async)
        .with('Project', personal_project.id, described_class::PROJECT_ASSOCIATIONS)
    end

    # The indexer only re-reads files changed since the last indexed commit, and a transfer
    # changes none, so these documents keep their old organization unless the reindex is forced.
    describe 'repository content' do
      it 'forces a commit reindex for the personal project' do
        allow(::Search::Elastic::CommitIndexerWorker).to receive(:perform_async)

        consume_event(subscriber: described_class, event: event)

        expect(::Search::Elastic::CommitIndexerWorker).to have_received(:perform_async)
          .with(personal_project.id, { 'force' => true })
      end

      it 'forces a wiki reindex for the personal project' do
        allow(ElasticWikiIndexerWorker).to receive(:perform_in)

        consume_event(subscriber: described_class, event: event)

        expect(ElasticWikiIndexerWorker).to have_received(:perform_in)
          .with(anything, personal_project.id, 'Project', { 'force' => true })
      end

      it 'leaves projects outside the event alone' do
        allow(::Search::Elastic::CommitIndexerWorker).to receive(:perform_async)

        consume_event(subscriber: described_class, event: event)

        expect(::Search::Elastic::CommitIndexerWorker).not_to have_received(:perform_async)
          .with(other_project.id, anything)
      end

      context 'when the project is not indexed' do
        before do
          allow_next_found_instance_of(Project) do |p|
            allow(p).to receive(:use_elasticsearch?).and_return(false)
          end
        end

        it 'leaves its repository alone, since repository content follows limited indexing' do
          expect(::Search::Elastic::CommitIndexerWorker).not_to receive(:perform_async)

          consume_event(subscriber: described_class, event: event)
        end
      end

      # A per-batch offset would restart at zero and pile the jobs into the first seconds.
      context 'when several personal projects move' do
        let_it_be(:second_project) do
          create(:project, namespace: user.namespace, organization: new_organization)
        end

        it 'keeps spreading the wiki jobs rather than restarting the offset' do
          intervals = []
          allow(ElasticWikiIndexerWorker).to receive(:perform_in) { |interval, *_rest| intervals << interval }

          consume_event(subscriber: described_class, event: event)

          expect(intervals).to match_array([0, 1])
        end
      end
    end
  end
end
