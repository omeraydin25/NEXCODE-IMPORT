# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../scripts/lib/assets_sha'

RSpec.describe 'gitlab:assets rake tasks', :silence_stdout, feature_category: :tooling do
  # The task's bare `system` calls run on the top-level object the rake file is loaded into.
  let(:rake_main) { TOPLEVEL_BINDING.receiver }

  before do
    Rake.application.rake_require('tasks/gitlab/assets')
  end

  describe 'gitlab:assets:compile' do
    before do
      allow(AssetsSha).to receive(:cached_assets_sha256).and_return('cached')
    end

    it 'does not build anything before it' do
      expect(Rake::Task['gitlab:assets:compile'].prerequisites).to be_empty
    end

    context 'when the assets are up to date' do
      before do
        allow(AssetsSha).to receive(:sha256_of_assets_impacting_compilation).and_return('cached')
      end

      it 'compiles nothing' do
        allow(FileUtils).to receive(:rm_rf).and_call_original
        expect(FileUtils).not_to receive(:rm_rf).with(array_including(AssetsSha::PUBLIC_ASSETS_DIR))
        expect(Gitlab::TaskHelpers).not_to receive(:invoke_and_time_task)

        run_rake_task('gitlab:assets:compile')
      end
    end

    context 'when the assets changed' do
      let(:invoked_tasks) { [] }

      before do
        # The task sets variables for the frontend build, which must not leak into other specs.
        allow(ENV).to receive(:[]=)
        allow(AssetsSha).to receive(:sha256_of_assets_impacting_compilation).and_return('current')
        allow(FileUtils).to receive(:rm_rf).and_call_original
        allow(FileUtils).to receive(:rm_rf).with(array_including(AssetsSha::PUBLIC_ASSETS_DIR))
        allow(Gitlab::TaskHelpers).to receive(:invoke_and_time_task) { |task| invoked_tasks << task }
        allow(Rake::Task).to receive(:[]).and_call_original
        allow(Rake::Task).to receive(:[]).with('css:install').and_return(instance_double(Rake::Task, clear: nil))
        allow(rake_main).to receive(:system).and_return(true)
      end

      it 'compiles the asset pipeline and the frontend, then checks the page bundle mixins' do
        run_rake_task('gitlab:assets:compile')

        expect(invoked_tasks).to eq(%w[
          gettext:compile
          rake:assets:precompile
          gitlab:assets:check_page_bundle_mixins_css_for_sideeffects
        ])
        expect(rake_main).to have_received(:system).with(start_with('yarn build'))
      end

      it 'no longer has a task rewriting URLs in Sprockets CSS' do
        expect(Rake::Task.task_defined?('gitlab:assets:fix_urls')).to be(false)
      end
    end
  end
end
