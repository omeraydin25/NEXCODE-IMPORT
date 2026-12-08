# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'gitlab:backup namespace rake tasks', :reestablished_active_record_base, :delete, feature_category: :backup_restore do
  include_context 'with gitlab:backup rake tasks'

  before(:all) do
    Rake.application.rake_require 'active_record/railties/databases'
    Rake.application.rake_require 'tasks/gitlab/backup'
    Rake.application.rake_require 'tasks/gitlab/shell'
    Rake.application.rake_require 'tasks/gitlab/db'
    Rake.application.rake_require 'tasks/cache'
  end

  describe 'backup' do
    before do
      # This reconnect makes our project fixture disappear, breaking the restore. Stub it out.
      allow(ApplicationRecord.connection).to receive(:reconnect!)
      allow(Ci::ApplicationRecord.connection).to receive(:reconnect!)
    end

    let!(:project) { create(:project_with_design, :repository) }

    describe 'backup create fails' do
      using RSpec::Parameterized::TableSyntax

      file_backup_error = Backup::FileBackupError.new('/tmp', '/tmp/backup/uploads')
      config = ActiveRecord::Base.configurations.find_db_config(Rails.env).configuration_hash
      db_file_name = File.join(Gitlab.config.backup.path, 'db', 'database.sql.gz')
      db_backup_error = Backup::DatabaseBackupError.new(config, db_file_name)

      where(:backup_target_class, :rake_task, :error) do
        Backup::Targets::Database | 'gitlab:backup:db:create'        | db_backup_error
        Backup::Targets::Files    | 'gitlab:backup:builds:create'    | file_backup_error
        Backup::Targets::Files    | 'gitlab:backup:uploads:create'   | file_backup_error
        Backup::Targets::Files    | 'gitlab:backup:artifacts:create' | file_backup_error
        Backup::Targets::Files    | 'gitlab:backup:pages:create'     | file_backup_error
        Backup::Targets::Files    | 'gitlab:backup:lfs:create'       | file_backup_error
        Backup::Targets::Files    | 'gitlab:backup:registry:create'  | file_backup_error
      end

      with_them do
        before do
          allow_next_instance_of(backup_target_class) do |instance|
            allow(instance).to receive(:dump).and_raise(error)
          end
        end

        it "raises an error with message" do
          expect do
            expect { run_rake_task(rake_task) }.to raise_error(SystemExit)
          end.to output(Regexp.new(error.message)).to_stdout_from_any_process
        end

        it "raises an error with message when subtask fails" do
          expect do
            run_rake_task('gitlab:backup:create')
          end.to raise_error(Backup::Error)
        end
      end
    end
  end
end
