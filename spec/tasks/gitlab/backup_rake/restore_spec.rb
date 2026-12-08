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

  describe 'backup_restore' do
    context 'with insufficient storage' do
      before do
        stub_env('BACKUP', '1')
        stub_env('BACKUP_SKIP_STORAGE_CHECK', nil)
        File.write(backup_path.join('1_gitlab_backup.tar'), 'backup')
        allow(Sys::Filesystem).to receive(:stat)
          .and_return(instance_double(Sys::Filesystem::Stat, bytes_available: 0))
      end

      it 'stops before restoring data and releases the PID file', :aggregate_failures, :silence_stdout do
        expect(Kernel).not_to receive(:system)
        expect_next_instance_of(::Backup::Manager) do |manager|
          expect(manager).not_to receive(:run_restore_task)
        end
        expect(Rake::Task['gitlab:shell:setup']).not_to receive(:invoke)

        expect { run_rake_task('gitlab:backup:restore') }.to raise_error(SystemExit) do |error|
          expect(error.status).to eq(1)
        end
        expect(File).not_to exist(backup_restore_pid_path)
      end
    end

    context 'with gitlab version' do
      before do
        allow(Dir).to receive(:glob).and_return(['1_gitlab_backup.tar'])
        allow(File).to receive(:exist?).and_return(true)
        allow(File).to receive(:exist?).with(backup_restore_pid_path).and_return(false)
        allow(Kernel).to receive(:system).and_return(true)
        allow(FileUtils).to receive_messages(cp_r: true, mv: true)
        allow(Rake::Task["gitlab:shell:setup"])
          .to receive(:invoke).and_return(true)
      end

      let(:gitlab_version) { Gitlab::VERSION }

      context 'when restore matches gitlab version' do
        before do
          allow(YAML).to receive(:safe_load_file)
            .and_return({ gitlab_version: gitlab_version })
          expect_next_instance_of(::Backup::Manager) do |manager|
            backup_task_ids.each do |t|
              task = manager.find_task(t)

              expect(manager).to receive(:run_restore_task).with(task).ordered
            end
            expect(manager).not_to receive(:run_restore_task)
          end
          expect(Rake::Task['gitlab:shell:setup']).to receive(:invoke)
        end

        it 'invokes restoration on match' do
          expect { run_rake_task('gitlab:backup:restore') }.to output.to_stdout_from_any_process
        end
      end
    end

    context 'when the restore directory is not empty' do
      before do
        # We only need a backup of the repositories and the DB for this test
        stub_env('SKIP', 'uploads,builds,artifacts,lfs,terraform_state,registry')
      end

      it 'removes stale data' do
        expect { run_rake_task('gitlab:backup:create') }.to output.to_stdout_from_any_process

        excluded_project = create(:project, :repository, name: 'mepmep')

        expect { run_rake_task('gitlab:backup:restore') }.to output.to_stdout_from_any_process

        raw_repo = excluded_project.repository.raw

        expect(Project.find_by_full_path(excluded_project.full_path)).to be_nil
        expect(raw_repo).not_to exist
      end
    end

    context 'when the backup was created with SKIP_REPOSITORIES_PATHS' do
      let!(:excluded_project) { create(:project, :small_repo) }

      before do
        # We only need a backup of the repositories and the DB for this test
        stub_env('SKIP', 'uploads,builds,artifacts,lfs,terraform_state,registry')
        stub_env('GITLAB_ASSUME_YES', '1')
      end

      it 'leaves the excluded repository in place' do
        stub_env('SKIP_REPOSITORIES_PATHS', excluded_project.full_path)

        expect { run_rake_task('gitlab:backup:create') }.to output.to_stdout_from_any_process

        stub_env('SKIP_REPOSITORIES_PATHS', nil)

        raw_repo = excluded_project.repository.raw

        expect { run_rake_task('gitlab:backup:restore') }.to output.to_stdout_from_any_process

        expect(raw_repo).to exist
      end
    end

    context 'when the backup is restored' do
      let!(:included_project) { create(:project_with_design, :repository) }
      let!(:original_checksum) { included_project.repository.checksum }

      before do
        expect { run_rake_task('gitlab:backup:create') }.to output.to_stdout_from_any_process

        backup_tar = Dir.glob(backup_path.join('*_gitlab_backup.tar')).last
        allow(Dir).to receive(:glob).and_return([backup_tar])
        allow(File).to receive(:exist?).and_return(true)
        allow(File).to receive(:exist?).with(backup_restore_pid_path).and_return(false)
        allow(Kernel).to receive(:system).and_return(true)
        allow(FileUtils).to receive_messages(cp_r: true, mv: true)
        allow(YAML).to receive(:safe_load_file)
          .and_return({ gitlab_version: Gitlab::VERSION })

        expect_next_instance_of(::Backup::Manager) do |manager|
          backup_task_ids.each do |t|
            task = manager.find_task(t)
            expect(manager).to receive(:run_restore_task).with(task).ordered
          end
          expect(manager).not_to receive(:run_restore_task)
        end

        expect(Rake::Task['gitlab:shell:setup']).to receive(:invoke)
      end

      it 'restores the data' do
        expect { run_rake_task('gitlab:backup:restore') }.to output.to_stdout_from_any_process

        raw_repo = included_project.repository.raw

        expect(raw_repo.empty?).to be(false)
        expect(included_project.repository.checksum).to eq(original_checksum)
      end
    end
  end
end
