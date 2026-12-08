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

    context 'with specific backup tasks' do
      before do
        stub_env('SKIP', 'db')
        allow_next_instance_of(Gitlab::BackupLogger) do |instance|
          allow(instance).to receive(:info).and_call_original
        end
      end

      it 'prints a progress message to stdout' do
        backup_rake_task_names.each do |task|
          expect { run_rake_task("gitlab:backup:#{task}:create") }.to output(/Dumping /).to_stdout_from_any_process
        end
      end

      it 'logs the progress to log file' do
        expect_logger_to_receive_messages([
          "Dumping database ... [SKIPPED]",
          "Dumping repositories ... ",
          "Dumping repositories ... done",
          "Dumping uploads ... ",
          "Dumping uploads ... done",
          "Dumping builds ... ",
          "Dumping builds ... done",
          "Dumping artifacts ... ",
          "Dumping artifacts ... done",
          "Dumping pages ... ",
          "Dumping pages ... done",
          "Dumping lfs objects ... ",
          "Dumping lfs objects ... done",
          "Dumping terraform states ... ",
          "Dumping terraform states ... done",
          "Dumping container registry images ... ",
          "Dumping container registry images ... done",
          "Dumping packages ... ",
          "Dumping packages ... done",
          "Dumping ci secure files ... ",
          "Dumping ci secure files ... done",
          "Dumping agent plan content ... ",
          "Dumping agent plan content ... done",
          "Dumping CI catalog bundles ... ",
          "Dumping CI catalog bundles ... done",
          "Dumping external diffs ... ",
          "Dumping external diffs ... done"
        ])

        backup_rake_task_names.each do |task|
          run_rake_task("gitlab:backup:#{task}:create")
        end
      end
    end

    context 'with concurrency settings' do
      before do
        # We only need a backup of the repositories for this test
        stub_env('SKIP', 'db,uploads,builds,artifacts,lfs,terraform_state,registry')

        create(:project_with_design, :repository)
      end

      it 'passes through concurrency environment variables' do
        stub_env('GITLAB_BACKUP_MAX_CONCURRENCY', 5)
        stub_env('GITLAB_BACKUP_MAX_STORAGE_CONCURRENCY', 2)

        expect(::Backup::Targets::Repositories).to receive(:new)
          .with(anything, strategy: anything, options: anything, storages: [], paths: [], skip_paths: [])
          .and_call_original
        expect(::Backup::GitalyBackup).to receive(:new).with(
          anything,
          max_parallelism: 5,
          storage_parallelism: 2,
          incremental: false,
          server_side: false
        ).and_call_original

        expect { run_rake_task('gitlab:backup:create') }.to output.to_stdout_from_any_process
      end
    end

    context 'when CRON env is set' do
      before do
        stub_env('CRON', '1')
      end

      it 'does not output to stdout' do
        expect { run_rake_task('gitlab:backup:create') }.not_to output.to_stdout_from_any_process
      end
    end
  end

  describe "Human Readable Backup Name" do
    it 'name has human readable time' do
      expect { run_rake_task('gitlab:backup:create') }.to output.to_stdout_from_any_process

      expect(backup_tar).to match(/\d+_\d{4}_\d{2}_\d{2}_\d+\.\d+\.\d+.*_gitlab_backup.tar$/)
    end
  end

  def expect_logger_to_receive_messages(messages)
    [Gitlab::BackupLogger, Gitlab::Backup::JsonLogger].each do |log_class|
      expect_any_instance_of(log_class) do |logger|
        messages.each do |message|
          allow(logger).to receive(:info).with(message).ordered
        end
      end
    end
  end
end
