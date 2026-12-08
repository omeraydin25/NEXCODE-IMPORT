# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabAppsHelper, feature_category: :team_planning do
  describe '#gitlab_apps_by_mount_point' do
    let_it_be(:project) { build_stubbed(:project, group: build_stubbed(:group)) }
    let_it_be(:pipeline) { build_stubbed(:ci_pipeline, project: project) }

    let(:controller_path) { 'projects/pipelines' }

    let(:current_pipeline) { pipeline }

    subject(:apps_by_mount_point) do
      helper.gitlab_apps_by_mount_point(project: project, pipeline: current_pipeline)
    end

    before do
      stub_const('Gitlab::Apps::APPS', [
        Gitlab::Apps::App.new(id: 'planner', title: 'GitLab Planner', icon: 'planning',
          url: 'https://planner.example.com/?theme=dark', mount_points: %i[pipeline])
      ])
      allow(helper).to receive(:controller).and_return(instance_double(ApplicationController,
        controller_path: controller_path))
    end

    it 'links the pipeline apps to their app page with the pipeline' do
      expect(apps_by_mount_point).to eq(pipeline: [{
        id: 'gitlab_app_planner',
        title: 'GitLab Planner',
        icon: 'planning',
        link: "/#{project.full_path}/-/apps/planner?pipeline_id=#{pipeline.id}"
      }])
    end

    context 'when the pipeline page has no pipeline' do
      let(:current_pipeline) { nil }

      it { is_expected.to be_empty }
    end

    context 'when the pipeline is not persisted' do
      let(:current_pipeline) { Ci::Pipeline.new(project: project) }

      it { is_expected.to be_empty }
    end

    context 'when the page has no mount points' do
      let(:controller_path) { 'projects/issues' }

      it { is_expected.to be_empty }
    end

    context 'when the gitlab_apps feature flag is disabled' do
      before do
        stub_feature_flags(gitlab_apps: false)
      end

      it { is_expected.to be_empty }
    end
  end
end
