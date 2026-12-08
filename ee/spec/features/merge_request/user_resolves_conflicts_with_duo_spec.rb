# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > User resolves conflicts with Duo', :js, feature_category: :code_review_workflow do
  include Ai::Catalog::TestHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) do
    create(:project, :repository, maintainers: user).tap do |project|
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true,
        duo_foundational_flows_enabled: true)
    end
  end

  let_it_be(:merge_request) do
    create(:merge_request, source_branch: 'conflict-resolvable', target_branch: 'conflict-start',
      source_project: project, merge_status: :unchecked, &:mark_as_unmergeable)
  end

  before_all do
    developer_flow = create(:ai_catalog_item, :with_foundational_flow_reference,
      foundational_flow_reference: 'developer/v1', organization: project.organization)
    create(:ai_catalog_item_consumer, project: project, item: developer_flow)
  end

  before do
    enable_ai_catalog
    stub_licensed_features(ai_workflows: true, ai_catalog: true, ai_features: true)
    stub_ability(user, project, create_duo_workflow_for_ci: true)
    sign_in(user)
  end

  it 'shows the Resolve with GitLab Duo button when the project has the Developer flow' do
    visit conflicts_project_merge_request_path(project, merge_request)

    expect(page).to have_button(s_('MergeConflict|Resolve with GitLab Duo'))
  end
end
