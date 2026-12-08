# frozen_string_literal: true

RSpec.shared_context 'with gitlab:backup rake tasks' do
  let(:enable_registry) { true }
  let(:backup_restore_pid_path) { "#{Rails.application.root}/tmp/backup_restore.pid" }
  let(:backup_rake_task_names) do
    %w[
      db repo uploads builds artifacts pages lfs terraform_state registry packages ci_secure_files agent_plan_content
      ci_catalog_bundles external_diffs
    ]
  end

  let(:backup_task_ids) do
    %w[
      db repositories uploads builds artifacts pages lfs terraform_state registry packages ci_secure_files
      agent_plan_content ci_catalog_bundles external_diffs
    ]
  end

  def tars_glob
    Dir.glob(backup_path.join('*_gitlab_backup.tar'))
  end

  def backup_tar
    tars_glob.first
  end

  def backup_path
    Pathname(Gitlab.config.backup.path)
  end

  before do
    stub_env('force', 'yes')
    allow(Sys::Filesystem).to receive(:stat).with(backup_path.to_s)
      .and_return(instance_double(Sys::Filesystem::Stat, bytes_available: 2**50))
    FileUtils.rm(tars_glob, force: true)
    FileUtils.mkdir_p('tmp/tests/public/uploads')
    reenable_backup_sub_tasks
    stub_container_registry_config(enabled: enable_registry)
  end

  after do
    FileUtils.rm(tars_glob, force: true)
    FileUtils.rm(backup_restore_pid_path, force: true)
    FileUtils.rm_rf('tmp/tests/public/uploads', secure: true)
  end

  def reenable_backup_sub_tasks
    backup_rake_task_names.each do |subtask|
      Rake::Task["gitlab:backup:#{subtask}:create"].reenable
    end
  end
end
