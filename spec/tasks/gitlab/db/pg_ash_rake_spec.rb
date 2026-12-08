# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'gitlab:db:pg_ash namespace rake tasks', feature_category: :database do
  let(:installer) { instance_double(Gitlab::Database::PgAsh::Installer) }

  before(:context) do
    Rake.application.rake_require 'tasks/gitlab/db/pg_ash'
  end

  before do
    allow(Gitlab::Database::PgAsh::Installer).to receive(:new).and_return(installer)
  end

  describe 'install' do
    before do
      allow(installer).to receive_messages(install: '2.0-beta1', sampling_warning: nil)
    end

    it 'reports a fresh install' do
      allow(installer).to receive(:installed_version).and_return(nil)

      expect { run_rake_task('gitlab:db:pg_ash:install') }
        .to output("pg_ash 2.0-beta1 installed.\n").to_stdout
    end

    it 'warns when samples will miss sessions' do
      allow(installer).to receive_messages(installed_version: nil, sampling_warning: 'GRANT pg_read_all_stats')

      expect { run_rake_task('gitlab:db:pg_ash:install') }
        .to output("pg_ash 2.0-beta1 installed.\n").to_stdout
        .and output("GRANT pg_read_all_stats\n").to_stderr
    end

    it 'aborts when a different version is installed' do
      allow(installer).to receive(:installed_version).and_return('1.5')
      allow(installer).to receive(:install)
        .and_raise(Gitlab::Database::PgAsh::Installer::VersionMismatchError, 'pg_ash 1.5 is installed')

      expect { run_rake_task('gitlab:db:pg_ash:install') }
        .to raise_error(SystemExit)
        .and output(/pg_ash 1.5 is installed/).to_stderr
    end

    it 'reports a re-apply when the same version is installed' do
      allow(installer).to receive(:installed_version).and_return('2.0-beta1')

      expect { run_rake_task('gitlab:db:pg_ash:install') }
        .to output("pg_ash 2.0-beta1 re-applied.\n").to_stdout
    end

    it 'aborts with the guidance message when the user cannot create the schema' do
      allow(installer).to receive(:installed_version).and_return(nil)
      allow(installer).to receive(:install)
        .and_raise(Gitlab::Database::PgAsh::Installer::PermissionError, 'GRANT CREATE ON DATABASE')

      expect { run_rake_task('gitlab:db:pg_ash:install') }
        .to raise_error(SystemExit)
        .and output(/GRANT CREATE ON DATABASE/).to_stderr
    end
  end

  describe 'uninstall' do
    it 'reports removal' do
      allow(installer).to receive(:uninstall).and_return(true)

      expect { run_rake_task('gitlab:db:pg_ash:uninstall') }.to output("pg_ash removed.\n").to_stdout
    end

    it 'reports when pg_ash was not installed' do
      allow(installer).to receive(:uninstall).and_return(false)

      expect { run_rake_task('gitlab:db:pg_ash:uninstall') }.to output("pg_ash is not installed.\n").to_stdout
    end
  end

  describe 'status' do
    it 'prints every metric' do
      allow(installer).to receive_messages(
        status: { 'version' => '2.0-beta1', 'sampling_enabled' => 'false' }, sampling_error: nil
      )

      expect { run_rake_task('gitlab:db:pg_ash:status') }
        .to output("version                      2.0-beta1\nsampling_enabled             false\n").to_stdout
    end

    it 'prints the metrics and aborts with the guidance message when the user cannot read pg_stat_activity' do
      allow(installer).to receive_messages(
        status: { 'version' => '2.0-beta1' }, sampling_error: 'GRANT SELECT ON pg_catalog.pg_stat_activity'
      )

      expect { run_rake_task('gitlab:db:pg_ash:status') }
        .to raise_error(SystemExit)
        .and output("version                      2.0-beta1\n").to_stdout
        .and output(/GRANT SELECT ON pg_catalog.pg_stat_activity/).to_stderr
    end

    it 'reports when pg_ash is not installed' do
      allow(installer).to receive(:status).and_return(nil)
      expect(installer).not_to receive(:sampling_error)

      expect { run_rake_task('gitlab:db:pg_ash:status') }.to output("pg_ash is not installed.\n").to_stdout
    end
  end

  describe 'report' do
    let(:report_task) { instance_double(Gitlab::Database::PgAsh::ReportTask, run: true) }

    before do
      allow(Gitlab::Database::PgAsh::ReportTask).to receive(:new).with(ENV, $stdout).and_return(report_task)
    end

    it 'runs the report task on the environment and stdout, and exits 0 for a complete report' do
      expect { run_rake_task('gitlab:db:pg_ash:report') }.not_to output.to_stderr

      expect(report_task).to have_received(:run)
    end

    it 'exits 1 after a report that has sections it could not read' do
      allow(report_task).to receive(:run).and_return(false)

      expect { run_rake_task('gitlab:db:pg_ash:report') }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
        .and output("Some sections of the report could not be read. See the errors in the report.\n").to_stderr
    end

    it 'exits 1 with the message of an invalid parameter' do
      allow(report_task).to receive(:run).and_raise(
        Gitlab::Database::PgAsh::ReportTask::InvalidParameterError, 'TO must be at least a minute after FROM')

      expect { run_rake_task('gitlab:db:pg_ash:report') }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
        .and output("TO must be at least a minute after FROM\n").to_stderr
    end
  end
end
