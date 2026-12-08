# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ProjectImportState, feature_category: :importers do
  include ::EE::GeoHelpers

  let_it_be_with_reload(:project) { create(:project) }

  before do
    stub_feature_flags(geo_project_repository_replication_v2: false)
  end

  describe 'transitions' do
    let(:import_state) { create(:import_state, :started, import_type: :github, project: project) }

    context 'on state transition: canceled => failed for mirrors' do
      context 'when project is a mirror' do
        let(:mirror_project) { create(:project, :mirror, :import_canceled) }
        let(:import_state) { mirror_project.import_state }

        it 'allows transition from canceled to failed' do
          expect(import_state).to be_canceled

          import_state.fail_op

          expect(import_state).to be_failed
        end
      end

      context 'when project is not a mirror' do
        let(:regular_project) { create(:project, :import_canceled) }
        let(:import_state) { regular_project.import_state }

        it 'does not allow transition from canceled to failed' do
          expect(import_state).to be_canceled

          import_state.fail_op

          expect(import_state).to be_canceled
        end
      end
    end

    context 'on state transition: [:none, :finished, :failed] => :scheduled' do
      let(:import_state) { create(:import_state, :failed, import_type: :github, project: project) }
      let(:jid) { '551d3ceac5f67a116719ce41' }

      before do
        allow(import_state.project).to receive(:add_import_job).and_return(jid)
        allow(Gitlab::Mirror).to receive(:increment_capacity).with(import_state.project_id)
      end

      it 'calls project import job and sets last_update_scheduled_at' do
        import_state.schedule

        expect(Gitlab::Mirror).not_to have_received(:increment_capacity)
        expect(import_state.project).to have_received(:add_import_job)
        expect(import_state.jid).to eq jid
        expect(import_state.last_update_scheduled_at).to be_within(1.second).of(Time.current)
      end

      context 'when project mirrored' do
        let(:mirror_project) { create(:project) }
        let(:import_state) { create(:import_state, :failed, :mirror, import_type: :github, project: mirror_project) }

        it 'increments mirror capacity' do
          import_state.schedule

          expect(Gitlab::Mirror).to have_received(:increment_capacity)
          expect(import_state.project).to have_received(:add_import_job)
          expect(import_state.jid).to eq jid
          expect(import_state.last_update_scheduled_at).to be_within(1.second).of(Time.current)
        end

        context 'when the previous pull timed out' do
          let(:import_state) { create(:import_state, :started, :mirror, import_type: :github, project: mirror_project) }

          it 'still reaches failed and can be rescheduled like a plain failure' do
            import_state.timed_out = true
            import_state.mark_as_failed('stuck')

            expect(import_state).to be_failed

            import_state.schedule

            expect(Gitlab::Mirror).to have_received(:increment_capacity)
            expect(import_state.project).to have_received(:add_import_job)
            expect(import_state).to be_scheduled
          end
        end
      end
    end

    context 'on state transition: [:started] => [:finished]' do
      let_it_be(:geo_primary_site) { create(:geo_node, :primary) }
      let_it_be(:geo_secondary_site) { create(:geo_node, :secondary) }

      context 'when Geo repository update events' do
        let(:import_state) { create(:import_state, :started, project: project) }

        context 'when on a primary site' do
          before do
            stub_current_geo_node(geo_primary_site)
            # Makes Gitlab::Geo.secondary_nodes.any? return true
            allow(::Gitlab::Geo).to receive(:secondary_nodes).and_return([''])
          end

          it 'calls Geo event code' do
            expect { import_state.finish }
              .to change { ::Geo::Event.where(replicable_name: :project_repository).count }.by(1)
          end

          it 'skips nil repositories without raising' do
            allow(project).to receive_messages(wiki_repository: nil, design_management_repository: nil)

            expect { import_state.finish }
              .to not_change { ::Geo::Event.where(replicable_name: :project_wiki_repository).count }
              .and not_change { ::Geo::Event.where(replicable_name: :design_management_repository).count }
          end

          it 'creates Geo events for wiki and design repositories when they exist' do
            create(:project_wiki_repository, project: project)
            create(:design_management_repository, project: project)

            wiki_events = ::Geo::Event.where(replicable_name: :project_wiki_repository, event_name: :updated)
            design_events = ::Geo::Event.where(replicable_name: :design_management_repository, event_name: :updated)

            expect { import_state.finish }
              .to change { wiki_events.count }.by(1)
              .and change { design_events.count }.by(1)
          end
        end

        context 'when on a secondary site' do
          before do
            stub_current_geo_node(geo_secondary_site)
          end

          it 'does not change the Geo::Event count' do
            expect { import_state.finish }.not_to change { ::Geo::Event.count }
          end
        end
      end

      using RSpec::Parameterized::TableSyntax

      where(:geo, :elasticsearch_indexing_enabled, :index_status_exists, :repository_indexing_expected) do
        :disabled  | true  | true  | true
        :disabled  | true  | false | true
        :disabled  | false | false | false
        :disabled  | false | true  | false

        :primary   | true  | true  | true
        :primary   | true  | false | true
        :primary   | false | false | false
        :primary   | false | true  | false

        :secondary | true  | false | false
        :secondary | true  | true  | false
        :secondary | false | true  | false
        :secondary | false | false | false
      end

      with_them do
        before do
          if geo == :primary
            stub_current_geo_node(geo_primary_site)
          elsif geo == :secondary
            stub_current_geo_node(geo_secondary_site)
          end

          allow(project).to receive(:use_elasticsearch?).and_return(elasticsearch_indexing_enabled)

          IndexStatus.create!(project: project, indexed_at: Time.current, last_commit: 'foo') if index_status_exists
        end

        it 'schedules a full index of the repository if indexing is expected' do
          if repository_indexing_expected
            expect(Search::Elastic::CommitIndexerWorker).to receive(:perform_async).with(import_state.project_id)
          else
            expect(Search::Elastic::CommitIndexerWorker).not_to receive(:perform_async)
          end

          import_state.finish
        end
      end

      context 'when zoekt indexing enabled for this project' do
        before do
          allow(project).to receive(:use_zoekt?).and_return(true)
        end

        it 'schedules a full index of the repository' do
          expect(Search::Zoekt).to receive(:index_async).with(import_state.project_id)

          import_state.finish
        end

        it 'schedules the index in the organization context of the project' do
          expect(Search::Zoekt).to receive(:index_async).with(import_state.project_id) do
            expect(Gitlab::ApplicationContext.current).to include(
              'meta.project' => project.full_path,
              'meta.organization_id' => project.organization_id
            )
          end

          import_state.finish
        end
      end

      context 'when zoekt indexing disabled for this project' do
        before do
          allow(project).to receive(:use_zoekt?).and_return(false)
        end

        it 'does not index the repository' do
          expect(Search::Zoekt).not_to receive(:index_async)

          import_state.finish
        end
      end

      context 'when the project is a mirror' do
        let_it_be_with_reload(:mirror_project) { create(:project) }

        before do
          allow(mirror_project).to receive_messages(use_zoekt?: true, use_elasticsearch?: true)
        end

        context 'and it has synced successfully before' do
          let(:import_state) do
            create(:import_state, :mirror, :started, project: mirror_project,
              last_update_at: 1.hour.ago, last_successful_update_at: 1.hour.ago)
          end

          it 'does not index, because the push path already did', :aggregate_failures do
            expect(Search::Zoekt).not_to receive(:index_async)
            expect(Search::Elastic::CommitIndexerWorker).not_to receive(:perform_async)

            import_state.finish
          end
        end

        context 'and it is syncing for the first time' do
          let(:import_state) { create(:import_state, :mirror, :started, project: mirror_project) }

          it 'indexes the repository', :aggregate_failures do
            expect(Search::Zoekt).to receive(:index_async).with(import_state.project_id)
            expect(Search::Elastic::CommitIndexerWorker).to receive(:perform_async).with(import_state.project_id)

            import_state.finish
          end
        end

        context 'and it holds no pull capacity' do
          let(:import_state) { create(:import_state, :mirror, :started, project: mirror_project) }

          before do
            ::Gitlab::Redis::SharedState.with { |r| r.srem('MIRROR_PULL_CAPACITY', mirror_project.id.to_s) }
          end

          it 'still runs the later transition callbacks', :aggregate_failures do
            expect(::Gitlab::Mirror.decrement_capacity(mirror_project.id)).to be(false)
            expect(import_state).to receive(:geo_handle_after_import_finished)
            expect(Search::Zoekt).to receive(:index_async).with(import_state.project_id)

            import_state.finish
          end
        end

        context 'and two updates run consecutively' do
          let(:import_state) { create(:import_state, :mirror, :started, project: mirror_project) }

          before do
            allow(mirror_project).to receive(:add_import_job)
          end

          it 'indexes the first sync only', :aggregate_failures do
            expect(Search::Zoekt).to receive(:index_async).with(import_state.project_id).once
            expect(Search::Elastic::CommitIndexerWorker).to receive(:perform_async).with(import_state.project_id).once

            import_state.finish

            import_state.schedule
            import_state.start
            import_state.finish
          end
        end
      end
    end
  end

  describe 'import data retention for continuous sync' do
    let_it_be_with_reload(:sync_project) { create(:project, :import_started, import_type: 'github') }
    let(:import_state) { sync_project.import_state }

    before do
      sync_project.build_or_assign_import_data(credentials: { user: 'oauth-token' }).save!
    end

    context 'when the sync repository is already provider_canonical' do
      before do
        create(:import_sync_repository, :oauth, project: sync_project, authority_state: :provider_canonical)
      end

      it 'keeps the import data when the import finishes' do
        import_state.finish

        expect(sync_project.reload.import_data.credentials[:user]).to eq('oauth-token')
      end

      it 'lets the sync authenticate after the import finishes' do
        import_state.finish

        expect(Import::Sync::Repositories::Authentication.for(sync_project.reload.import_sync_repository)
          .http_authorization_header).to be_present
      end
    end

    context 'when the sync repository is still provisioning' do
      before do
        create(:import_sync_repository, :oauth, project: sync_project)
      end

      it 'drops the import data when the import is canceled' do
        expect { import_state.cancel }.to change { ProjectImportData.count }.by(-1)
      end

      it 'drops the import data when the import fails' do
        expect { import_state.fail_op }.to change { ProjectImportData.count }.by(-1)
      end

      it 'drops the import data when the import finishes' do
        expect { import_state.finish }.to change { ProjectImportData.count }.by(-1)
      end
    end

    context 'without a sync repository' do
      it 'drops the import data when the import finishes' do
        expect { import_state.finish }.to change { ProjectImportData.count }.by(-1)
      end
    end
  end

  describe 'releasing the sync repository when the import does not finish' do
    let_it_be_with_reload(:sync_project) { create(:project, :import_started, import_type: 'github') }
    let(:import_state) { sync_project.import_state }

    context 'when the sync repository is still provisioning' do
      let!(:sync_repository) { create(:import_sync_repository, :oauth, project: sync_project) }

      %i[fail_op cancel].each do |event|
        it "moves the sync repository to bootstrap_canceled without recording a failure on #{event}" do
          Sidekiq::Testing.inline! { import_state.public_send(event) }

          expect(sync_repository.reload).to be_bootstrap_canceled
          expect(sync_project.import_failures).to be_empty
        end
      end
    end

    context 'when the sync repository is provider_canonical' do
      let(:client) { instance_double(Gitlab::GithubImport::Client, parallel?: true) }
      let!(:sync_repository) do
        create(
          :import_sync_repository,
          :oauth,
          project: sync_project,
          authority_state: :provider_canonical,
          provider_webhook_xid: 42,
          webhook_secret: 'webhook-secret'
        )
      end

      before do
        sync_project.build_or_assign_import_data(credentials: { user: 'oauth-token' }).save!
        allow(Gitlab::GithubImport).to receive(:new_client_for).and_return(client)
        allow(client).to receive(:delete_hook)
      end

      %i[fail_op cancel].each do |event|
        it "moves the row to bootstrap_canceled, deletes the webhook and removes the import data on #{event}" do
          Sidekiq::Testing.inline! { import_state.public_send(event) }

          expect(client).to have_received(:delete_hook).with(sync_repository.provider_repository_xid, 42).once
          expect(sync_repository.reload).to have_attributes(
            authority_state: 'bootstrap_canceled',
            provider_webhook_xid: nil,
            webhook_secret: nil
          )
          expect(sync_project.reload.import_data).to be_nil
        end
      end

      it 'keeps the row and the import data when the import finishes' do
        expect(Import::Sync::Repositories::ReleaseUnfinishedImportWorker).not_to receive(:perform_async)

        Sidekiq::Testing.inline! { import_state.finish }

        expect(sync_repository.reload).to be_provider_canonical
        expect(sync_project.reload.import_data.credentials[:user]).to eq('oauth-token')
      end
    end

    context 'when the sync repository is disconnected' do
      let!(:sync_repository) do
        create(:import_sync_repository, :oauth, :token_revoked, project: sync_project, provider_webhook_xid: 42)
      end

      it 'moves the row to bootstrap_canceled, enqueues the cleanup and leaves the project writable' do
        stub_feature_flags(github_continuous_import_enforcement: true)
        allow(Import::Sync::Repositories::StopCleanupWorker).to receive(:perform_async)
        expect(Import::Sync::Projects::WritePolicy.read_only?(sync_project)).to be(true)

        Sidekiq::Testing.inline! { import_state.fail_op }

        expect(sync_repository.reload).to have_attributes(
          authority_state: 'bootstrap_canceled', disconnect_reason: nil, restore_authority_state: nil
        )
        expect(Import::Sync::Repositories::StopCleanupWorker).to have_received(:perform_async).with(sync_repository.id)
        expect(Import::Sync::Projects::WritePolicy.read_only?(sync_project.reload)).to be(false)
      end
    end

    context 'when the sync repository is in a state the release never touches' do
      using RSpec::Parameterized::TableSyntax

      where(:state) { %i[cutting_over cutover_failed gitlab_canonical bootstrap_canceled] }

      with_them do
        it 'enqueues nothing and leaves the row alone' do
          sync_repository = create(:import_sync_repository, :oauth, project: sync_project, authority_state: state)

          expect(Import::Sync::Repositories::ReleaseUnfinishedImportWorker).not_to receive(:perform_async)

          import_state.fail_op

          expect(sync_repository.reload.authority_state).to eq(state.to_s)
        end
      end
    end

    context 'without a sync repository' do
      it 'enqueues nothing' do
        expect(Import::Sync::Repositories::ReleaseUnfinishedImportWorker).not_to receive(:perform_async)

        import_state.fail_op
      end
    end

    context 'when the import is not from GitHub' do
      let_it_be_with_reload(:sync_project) { create(:project, :import_started, import_type: 'gitlab_project') }

      it 'enqueues nothing' do
        create(:import_sync_repository, :oauth, project: sync_project)

        expect(Import::Sync::Repositories::ReleaseUnfinishedImportWorker).not_to receive(:perform_async)

        import_state.fail_op
      end
    end
  end

  describe 'writing status rows when the import does not finish' do
    let_it_be_with_reload(:imported_project) { create(:project, :import_started, import_type: 'gitlab_project') }
    let(:import_state) { imported_project.import_state }

    %i[fail_op cancel].each do |event|
      it "writes the status rows on #{event}" do
        expect(::WorkItems::Statuses::BackfillProjectRowsWorker).to receive(:perform_async).with(imported_project.id)

        import_state.public_send(event)
      end
    end

    it 'leaves a finished import to after_import' do
      expect(::WorkItems::Statuses::BackfillProjectRowsWorker).not_to receive(:perform_async)

      import_state.finish
    end

    it 'does not write status rows for a fork' do
      allow(import_state.project).to receive(:forked?).and_return(true)

      expect(::WorkItems::Statuses::BackfillProjectRowsWorker).not_to receive(:perform_async)

      import_state.fail_op
    end

    it 'does not write status rows for a mirror' do
      allow(import_state.project).to receive(:mirror?).and_return(true)

      expect(::WorkItems::Statuses::BackfillProjectRowsWorker).not_to receive(:perform_async)

      import_state.fail_op
    end
  end

  describe 'when create' do
    it 'sets next execution timestamp to now' do
      travel_to(Time.current) do
        import_state = create(:import_state, :mirror)

        expect(import_state.next_execution_timestamp).to be_like_time(Time.current)
      end
    end
  end

  describe '#in_progress?' do
    let(:traits) { [] }
    let(:import_state) { create(:import_state, *traits, import_url: Project::UNKNOWN_IMPORT_URL) }

    shared_examples 'import in progress' do |status|
      context 'when project is not a mirror and repository is empty' do
        let(:traits) { [status] }

        it 'returns true' do
          expect(import_state.in_progress?).to be_truthy
        end
      end

      context 'when project is a mirror' do
        let(:traits) { [status, :mirror] }

        context 'when repository is empty' do
          it 'returns true' do
            expect(import_state.in_progress?).to be_truthy
          end
        end
      end

      context 'when repository is not empty' do
        let(:traits) { [status, :repository] }

        it 'returns true' do
          expect(import_state.in_progress?).to be_truthy
        end
      end

      context 'when project is a mirror and repository is not empty' do
        let(:traits) { [status, :mirror, :repository] }

        it 'returns false' do
          expect(import_state.in_progress?).to be_falsey
        end
      end
    end

    context 'when import status is scheduled' do
      it_behaves_like 'import in progress', :scheduled
    end

    context 'when import status is started' do
      it_behaves_like 'import in progress', :started
    end

    context 'when import status is finished' do
      let(:traits) { [:finished] }

      it 'returns false' do
        expect(import_state.in_progress?).to be_falsey
      end
    end
  end

  describe 'hard failing a mirror' do
    it 'sends a notification' do
      import_state = create(:import_state, :mirror, :started, retry_count: Gitlab::Mirror::MAX_RETRY)

      expect_any_instance_of(EE::NotificationService).to receive(:mirror_was_hard_failed).with(import_state.project)

      import_state.fail_op
    end
  end

  describe 'mirror has an unrecoverable failure' do
    let_it_be_with_reload(:import_state) do
      create(:import_state, :mirror, :started, last_error: 'SSL certificate problem: certificate has expired')
    end

    it 'sends a notification' do
      expect_any_instance_of(EE::NotificationService).to receive(:mirror_was_hard_failed).with(import_state.project)

      import_state.fail_op
    end

    it 'marks import state as hard_failed' do
      import_state.fail_op

      expect(import_state.hard_failed?).to be_truthy
    end

    it 'does not set next execution timestamp' do
      expect { import_state.fail_op }.not_to change { import_state.next_execution_timestamp }
    end
  end

  describe '#mirror_waiting_duration' do
    let(:import_state) { create(:import_state, :scheduled, :mirror) }

    it 'returns in seconds the time spent in the queue' do
      import_state.last_update_started_at = import_state.last_update_scheduled_at + 5.minutes

      expect(import_state.mirror_waiting_duration).to eq(300)
    end

    context 'when account does not have a license' do
      before do
        stub_licensed_features(repository_mirrors: false)
      end

      it 'returns in seconds the time spent in the queue' do
        import_state.last_update_started_at = import_state.last_update_scheduled_at + 1.minute

        expect(import_state.mirror_waiting_duration).to eq(60)
      end
    end

    context 'when import state is not mirror' do
      let(:import_state) { create(:import_state, :scheduled) }

      it { expect(import_state.mirror_waiting_duration).to be_nil }
    end
  end

  describe '#mirror_update_duration' do
    let(:import_state) { create(:import_state, :started, :mirror) }

    it 'returns in seconds the time spent updating' do
      import_state.last_update_at = import_state.last_update_started_at + 5.minutes

      expect(import_state.mirror_update_duration).to eq(300)
    end

    context 'when account does not have a license' do
      before do
        stub_licensed_features(repository_mirrors: false)
      end

      it 'returns in seconds the time spent in the queue' do
        import_state.last_update_at = import_state.last_update_started_at + 1.minute

        expect(import_state.mirror_update_duration).to eq(60)
      end
    end

    context 'when import state is not mirror' do
      let(:import_state) { create(:import_state, :scheduled) }

      it { expect(import_state.mirror_update_duration).to be_nil }
    end
  end

  describe '#updating_mirror?' do
    shared_examples 'updating mirror' do |status|
      context 'with repository' do
        it 'returns false' do
          import_state = create(:import_state, status, :repository)

          expect(import_state.updating_mirror?).to be_falsey
        end
      end

      context 'with mirror' do
        it 'returns false' do
          import_state = create(:import_state, status, :mirror)

          expect(import_state.updating_mirror?).to be_falsey
        end
      end

      context 'with mirror and repository' do
        it 'returns false' do
          import_state = create(:import_state, status, :mirror, :repository)

          expect(import_state.updating_mirror?).to be_truthy
        end
      end
    end

    context 'when scheduled' do
      it_behaves_like 'updating mirror', :scheduled
    end

    context 'when started' do
      it_behaves_like 'updating mirror', :started
    end
  end

  describe '#mirror_update_due?' do
    context 'when mirror is expected to run soon' do
      it 'returns true' do
        import_state = create(
          :import_state,
          :finished,
          :mirror,
          :repository,
          next_execution_timestamp: Time.current - 2.minutes
        )

        expect(import_state.mirror_update_due?).to be true
      end
    end

    context 'when the project is archived' do
      using RSpec::Parameterized::TableSyntax

      let_it_be_with_reload(:group) { create(:group, :archived) }
      let_it_be_with_reload(:project) { create(:project, :repository, group: group) }

      let_it_be_with_reload(:import_state) do
        create(
          :import_state,
          :finished,
          :mirror,
          project: project,
          next_execution_timestamp: Time.current - 2.minutes
        )
      end

      where(:project_archived, :group_archived, :expected_result) do
        false | false | true
        false | true  | false
        true  | false | false
      end

      with_them do
        before do
          project.update!(archived: project_archived)
          group.update!(archived: group_archived)
        end

        subject(:mirror_update_due?) { import_state.mirror_update_due? }

        it { is_expected.to be(expected_result) }
      end
    end

    context 'when the project pending_delete' do
      let(:import_state) do
        create(
          :import_state,
          :finished,
          :mirror,
          :repository,
          next_execution_timestamp: Time.current - 2.minutes
        )
      end

      it 'returns false' do
        import_state.project.update_column(:pending_delete, true)

        expect(import_state.mirror_update_due?).to be false
      end
    end

    context 'when mirror has no content' do
      it 'returns false' do
        import_state = create(:import_state, :finished, :mirror)
        import_state.next_execution_timestamp = Time.current - 2.minutes

        expect(import_state.mirror_update_due?).to be false
      end
    end

    context 'when mirror is hard_failed' do
      it 'returns false' do
        import_state = create(:import_state, :hard_failed, :mirror, :repository)

        expect(import_state.mirror_update_due?).to be false
      end
    end

    context 'when mirror is updating' do
      it 'returns false when scheduled' do
        import_state = create(:import_state, :scheduled, :mirror, :repository)

        expect(import_state.mirror_update_due?).to be false
      end
    end

    context 'when next_execution_timestamp is nil' do
      it 'returns false' do
        import_state = create(:import_state, :finished, :mirror, :repository)
        import_state.next_execution_timestamp = nil

        expect(import_state.mirror_update_due?).to be false
      end
    end
  end

  describe '#last_update_status' do
    context 'when not a mirror' do
      it 'returns nil' do
        import_state = create(:import_state)

        expect(import_state.last_update_status).to be_nil
      end
    end

    context 'when mirror' do
      let_it_be_with_reload(:import_state) { create(:import_state, :mirror) }

      context 'when mirror has not updated' do
        it 'returns nil' do
          expect(import_state.last_update_status).to be_nil
        end
      end

      context 'when mirror has updated' do
        let(:timestamp) { Time.current }

        before do
          import_state.last_update_at = timestamp
        end

        context 'when last update time equals the time of the last successful update' do
          it 'returns success' do
            import_state.last_successful_update_at = timestamp

            expect(import_state.last_update_status).to eq(:success)
          end
        end

        context 'when last update time does not equal the time of the last successful update' do
          it 'returns failed' do
            import_state.last_successful_update_at = timestamp - 1.minute

            expect(import_state.last_update_status).to eq(:failed)
          end
        end
      end
    end
  end

  describe '#ever_updated_successfully' do
    it 'returns false when project is not a mirror' do
      import_state = create(:import_state)

      expect(import_state.ever_updated_successfully?).to be_falsey
    end

    context 'when mirror' do
      let_it_be_with_reload(:import_state) { create(:import_state, :mirror) }

      it 'returns false when project never updated' do
        expect(import_state.ever_updated_successfully?).to be_falsey
      end

      it 'returns false when first update failed' do
        import_state.last_update_at = Time.current

        expect(import_state.ever_updated_successfully?).to be_falsey
      end

      it 'returns true when a successful update timestamp exists' do
        # It does not matter if the last update was successful or not
        import_state.last_update_at = Time.current
        import_state.last_successful_update_at = Time.current - 5.minutes

        expect(import_state.ever_updated_successfully?).to be_truthy
      end
    end
  end

  describe '#set_next_execution_timestamp' do
    let(:import_state) { create(:import_state, :mirror, :finished) }
    let!(:timestamp) { Time.current.change(usec: 0) }
    let!(:jitter) { 2.seconds }

    before do
      allow_next_instance_of(described_class) do |instance|
        allow(instance).to receive(:rand).and_return(jitter)
      end
    end

    context 'when base delay is lower than mirror_max_delay' do
      before do
        import_state.last_update_started_at = timestamp - 2.minutes
      end

      context 'when retry count is 0' do
        it 'applies transition successfully' do
          expect_next_execution_timestamp(import_state, timestamp + 52.minutes)
        end
      end

      context 'when incrementing retry count' do
        it 'applies transition successfully' do
          import_state.retry_count = 2
          import_state.increment_retry_count

          expect_next_execution_timestamp(import_state, timestamp + 156.minutes)
        end
      end
    end

    context 'when boundaries are surpassed' do
      let!(:mirror_jitter) { 30.seconds }

      before do
        allow(Gitlab::Mirror).to receive(:rand).and_return(mirror_jitter)
      end

      context 'when last_update_started_at is nil' do
        it 'applies transition successfully' do
          expect_next_execution_timestamp(import_state, timestamp + 30.minutes + mirror_jitter)
        end
      end

      context 'when base delay is lower than mirror min_delay' do
        before do
          import_state.last_update_started_at = timestamp - 1.second
        end

        context 'when resetting retry count' do
          it 'applies transition successfully' do
            expect_next_execution_timestamp(import_state, timestamp + 30.minutes + mirror_jitter)
          end
        end

        context 'when incrementing retry count' do
          it 'applies transition successfully' do
            import_state.retry_count = 3
            import_state.increment_retry_count

            expect_next_execution_timestamp(import_state, timestamp + 122.minutes)
          end
        end
      end

      context 'when base delay is higher than mirror_max_delay' do
        let(:max_timestamp) { timestamp + Gitlab::CurrentSettings.mirror_max_delay.minutes }

        before do
          import_state.last_update_started_at = timestamp - 1.hour
        end

        context 'when resetting retry count' do
          it 'applies transition successfully' do
            expect_next_execution_timestamp(import_state, max_timestamp + mirror_jitter)
          end
        end

        context 'when incrementing retry count' do
          it 'applies transition successfully' do
            import_state.retry_count = 2
            import_state.increment_retry_count

            expect_next_execution_timestamp(import_state, max_timestamp + mirror_jitter)
          end
        end
      end
    end

    def expect_next_execution_timestamp(import_state, new_timestamp)
      travel_to(timestamp) do
        expect do
          import_state.set_next_execution_timestamp
        end.to change { import_state.next_execution_timestamp }.to eq(new_timestamp)
      end
    end
  end

  describe '#force_import_job!' do
    it 'returns nil if mirror is about to update' do
      import_state = create(
        :import_state,
        :repository,
        :mirror,
        next_execution_timestamp: Time.current - 2.minutes
      )

      expect(import_state.force_import_job!).to be_nil
    end

    it 'returns nil when mirror is updating' do
      import_state = create(:import_state, :repository, :mirror, :started)

      expect(import_state.force_import_job!).to be_nil
    end

    it 'sets next execution timestamp to 5 minutes ago and schedules UpdateAllMirrorsWorker' do
      timestamp = Time.current
      import_state = create(:import_state, :mirror)

      expect(UpdateAllMirrorsWorker).to receive(:perform_async)

      travel_to(timestamp) do
        expect { import_state.force_import_job! }.to change { import_state.next_execution_timestamp }.to(5.minutes.ago)
      end
    end

    context 'when mirror is hard failed' do
      it 'resets retry count and schedules a mirroring worker' do
        timestamp = Time.current
        import_state = create(:import_state, :mirror, :hard_failed)

        expect(UpdateAllMirrorsWorker).to receive(:perform_async)

        travel_to(timestamp) do
          expect { import_state.force_import_job! }.to change { import_state.retry_count }.to(0)
          expect(import_state.next_execution_timestamp).to be_like_time(5.minutes.ago)
        end
      end
    end
  end

  describe '#reset_retry_count' do
    let(:import_state) { create(:import_state, :mirror, :finished, retry_count: 3) }

    it 'resets retry_count to 0' do
      expect { import_state.reset_retry_count }.to change { import_state.retry_count }.from(3).to(0)
    end
  end

  describe '#increment_retry_count' do
    let(:import_state) { create(:import_state, :mirror, :finished) }

    it 'increments retry_count' do
      expect { import_state.increment_retry_count }.to change { import_state.retry_count }.from(0).to(1)
    end
  end

  describe '#set_max_retry_count' do
    let(:import_state) { create(:import_state, :mirror, :failed) }

    it 'sets retry_count to max' do
      expect { import_state.set_max_retry_count }
        .to change { import_state.retry_count }.from(0).to(Gitlab::Mirror::MAX_RETRY + 1)
    end
  end

  describe '#unrecoverable_failure?' do
    subject { import_state.unrecoverable_failure? }

    let(:import_state) { create(:import_state, :mirror, :failed, last_error: last_error) }
    let(:last_error) do
      <<~MSG
        fetch remote: "fatal: unable to access \'https://expired_cert.host\': SSL certificate problem: certificate has expired\n": exit status 128
      MSG
    end

    it { is_expected.to be_truthy }

    context 'when error is recoverable' do
      let(:last_error) do
        <<~MSG
          fetch remote: "fatal: unable to access \'host\': Failed to connect to host port 80: Connection timed out\n": exit status 128
        MSG
      end

      it { is_expected.to be_falsey }
    end

    context 'when error is missing' do
      let(:last_error) { nil }

      it { is_expected.to be_falsey }
    end

    context 'when import_state is not failed' do
      let(:import_state) { create(:import_state, :mirror, :finished, last_error: last_error) }

      it { is_expected.to be_falsey }
    end
  end

  describe '#mark_as_failed' do
    let(:user) { 'user @!#' }
    let(:password) { 'p w d@ #@' }
    let(:error_message) do
      <<~MSG
        remote: Not Found
        fatal: repository `http://#{user}:#{password}@gitlab.com/group/project.git` not found
      MSG
    end

    let(:sanitized_message) do
      <<~MSG
        remote: Not Found
        fatal: repository `http://*****:*****@gitlab.com/group/project.git` not found
      MSG
    end

    it 'updates last_error with a sanitized error message' do
      import_data = ProjectImportData.new(
        data: { 'test' => 'some data' },
        credentials: { user: user, password: password }
      )
      project = create(:project, import_data: import_data)
      import_state = create(:import_state, :started, project: project)
      import_state.mark_as_failed(error_message)

      expect(import_state.last_error).to eq(sanitized_message)
    end
  end

  describe '#archived' do
    using RSpec::Parameterized::TableSyntax

    let_it_be_with_reload(:root_group) { create(:group) }
    let_it_be_with_reload(:subgroup) { create(:group, parent: root_group) }
    let_it_be_with_reload(:project) { create(:project, namespace: subgroup) }
    let_it_be_with_reload(:import_state) { create(:import_state, project: project) }

    where(:project_archived, :subgroup_archived, :root_group_archived, :expected_result) do
      false | false | false | false
      true  | false | false | true
      false | true  | false | true
      false | false | true  | true
    end

    with_them do
      before do
        project.update!(archived: project_archived)
        subgroup.update!(archived: subgroup_archived)
        root_group.update!(archived: root_group_archived)
      end

      it 'returns the expected archived status' do
        expect(import_state.archived).to eq(expected_result)
      end
    end
  end

  describe 'import lifecycle events for custom project templates' do
    let_it_be_with_reload(:project) { create(:project, :import_started, import_type: 'gitlab_custom_project_template') }

    it 'does not track the start_project_import event' do
      project.import_state.update!(status: :scheduled)

      expect { project.import_state.start }
        .not_to trigger_internal_events('start_project_import')
    end

    it 'does not track the finish_project_import event' do
      expect { project.import_state.finish }
        .not_to trigger_internal_events('finish_project_import')
    end
  end
end
