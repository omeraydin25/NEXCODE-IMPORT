# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::RunnersController, feature_category: :fleet_visibility do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: user) }
  let_it_be(:runner) { create(:ci_runner, :project, projects: [project]) }

  before do
    sign_in(user)
  end

  shared_examples 'controller pushes maintenance note feature' do
    it 'enables runner_maintenance_note_for_namespace licensed feature' do
      expect_next_instance_of(described_class) do |controller|
        expect(controller).to receive(:push_licensed_feature).with(:runner_maintenance_note_for_namespace, project)
      end

      make_request
    end
  end

  describe 'GET /:namespace/:project/-/runners/new' do
    let(:make_request) { get new_project_runner_path(project) }

    it_behaves_like 'controller pushes maintenance note feature'
  end

  describe 'GET /:namespace/:project/-/runners/:id' do
    let(:make_request) { get project_runner_path(project, runner) }

    it_behaves_like 'controller pushes maintenance note feature'
  end

  describe 'GET /:namespace/:project/-/runners/:id/edit' do
    let(:make_request) { get edit_project_runner_path(project, runner) }

    it_behaves_like 'controller pushes maintenance note feature'
  end
end
