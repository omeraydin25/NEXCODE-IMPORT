# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::ElasticsearchController, :enable_admin_mode, feature_category: :global_search do
  let_it_be(:admin) { create(:admin) }
  let(:elasticsearch_settings_redirect) { search_admin_application_settings_path(anchor: 'js-elasticsearch-settings') }
  let(:reindexing_redirect) { search_admin_application_settings_path(anchor: 'js-elasticsearch-reindexing') }

  before do
    sign_in(admin)
  end

  describe 'POST /admin/elasticsearch/enqueue_index' do
    it 'starts indexing' do
      expect(::Search::Elastic::ReindexingService).to receive(:execute)

      post admin_elasticsearch_enqueue_index_path

      expect(response).to redirect_to elasticsearch_settings_redirect
    end
  end

  describe 'POST /admin/elasticsearch/trigger_reindexing' do
    let(:params) do
      { search_elastic_reindexing_task: { elasticsearch_max_slices_running: 60, elasticsearch_slice_multiplier: 2 } }
    end

    it 'creates a reindexing task' do
      expect_next_instance_of(Search::Elastic::ReindexingTask) do |task|
        expect(task).to receive(:save).and_return(true)
      end

      post admin_elasticsearch_trigger_reindexing_path, params: params

      expect(flash[:notice]).to include('reindexing triggered')
      expect(response).to redirect_to reindexing_redirect
    end

    it 'does not create a reindexing task if there is another one' do
      allow(Search::Elastic::ReindexingTask).to receive(:current).and_return(build(:elastic_reindexing_task))

      post admin_elasticsearch_trigger_reindexing_path, params: params

      expect(flash[:warning]).to include('already in progress')
      expect(response).to redirect_to reindexing_redirect
    end

    it 'does not create a reindexing task if a required param is nil' do
      params = {
        search_elastic_reindexing_task: { elasticsearch_max_slices_running: nil, elasticsearch_slice_multiplier: 2 }
      }
      post admin_elasticsearch_trigger_reindexing_path, params: params

      expect(flash[:alert]).to include('Elasticsearch reindexing was not started')
      expect(response).to redirect_to reindexing_redirect
    end
  end

  describe 'POST /admin/elasticsearch/cancel_index_deletion' do
    let(:task) { create(:elastic_reindexing_task, state: :success, delete_original_index_at: Time.current) }

    it 'sets delete_original_index_at to nil' do
      post admin_elasticsearch_cancel_index_deletion_path, params: { task_id: task.id }

      expect(task.reload.delete_original_index_at).to be_nil
      expect(flash[:notice]).to include('deletion is canceled')
      expect(response).to redirect_to reindexing_redirect
    end
  end

  describe 'POST /admin/elasticsearch/retry_migration' do
    let(:migration) { Elastic::DataMigrationService.migrations.last }

    it 'deletes the migration record and drops the halted cache' do
      helper = instance_double(Search::Elastic::Helper)
      allow(Search::Elastic::Helper).to receive(:default).and_return(helper)
      expect(helper).to receive(:delete_migration_record).with(migration)
      allow(Elastic::MigrationRecord).to receive(:new).and_call_original
      allow(Elastic::MigrationRecord).to receive(:new)
        .with(version: migration.version, name: migration.name, filename: migration.filename).and_return(migration)
      allow(Elastic::DataMigrationService).to receive(:migration_halted?).and_return(false)
      allow(Elastic::DataMigrationService).to receive(:migration_halted?).with(migration).and_return(true, false)
      expect(Elastic::DataMigrationService.halted_migrations?).to be_truthy

      post admin_elasticsearch_retry_migration_path, params: { version: migration.version }

      expect(Elastic::DataMigrationService.halted_migrations?).to be_falsey
      expect(flash[:notice]).to include('Migration has been scheduled to be retried')
      expect(response).to redirect_to elasticsearch_settings_redirect
    end
  end
end
