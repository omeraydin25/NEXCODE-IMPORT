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

  describe 'verifying a backup' do
    it 'delegates to Backup::Manager#verify!' do
      expect_next_instance_of(::Backup::Manager) do |manager|
        expect(manager).to receive(:verify!)
      end

      run_rake_task('gitlab:backup:verify')
    end
  end

  describe 'reset_pool_repositories' do
    it 'delegates to Tasks::Gitlab::Backup#reset_pool_repositories!' do
      expect(Tasks::Gitlab::Backup).to receive(:reset_pool_repositories!)

      run_rake_task('gitlab:backup:repo:reset_pool_repositories')
    end
  end
end
