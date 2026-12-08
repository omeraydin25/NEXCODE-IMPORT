# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project active tab', :js, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, namespace: user.namespace) }

  before do
    sign_in(user)
  end

  context 'on project Analytics/Insights' do
    before do
      stub_licensed_features(insights: true)

      visit project_insights_path(project)

      # Wait for Insights chart skeletons to clear so background
      # CSRF calls via POST /insights/query aren't bound to the next test
      find_by_testid('insights-charts')
      page.has_no_css?('[data-testid="skeleton-chart-bar"]')
    end

    it_behaves_like 'page has active tab', _('Analyze')
    it_behaves_like 'page has active sub tab', _('Insights')
  end

  context 'on project Analytics/Code Review' do
    before do
      stub_licensed_features(code_review_analytics: true)

      visit project_analytics_code_reviews_path(project)
    end

    it_behaves_like 'page has active tab', _('Analyze')
    it_behaves_like 'page has active sub tab', _('Code review')
  end

  context 'on project CI/CD' do
    context 'when browsing Pipelines tabs' do
      let_it_be(:pipeline) { create(:ci_pipeline, project: project) }

      context 'on the Security tab' do
        before do
          visit security_project_pipeline_path(project, pipeline)
        end

        it_behaves_like 'page has active tab', 'Pinned'
        it_behaves_like 'page has collapsed active tab', _('Build')
        it_behaves_like 'page has active sub tab', _('Pipelines')
      end

      context 'on the Licenses tab' do
        before do
          visit licenses_project_pipeline_path(project, pipeline)
        end

        it_behaves_like 'page has active tab', 'Pinned'
        it_behaves_like 'page has collapsed active tab', _('Build')
        it_behaves_like 'page has active sub tab', _('Pipelines')
      end

      context 'on the Code Quality tab' do
        before do
          visit codequality_report_project_pipeline_path(project, pipeline)
        end

        it_behaves_like 'page has active tab', 'Pinned'
        it_behaves_like 'page has collapsed active tab', _('Build')
        it_behaves_like 'page has active sub tab', _('Pipelines')
      end
    end
  end
end
