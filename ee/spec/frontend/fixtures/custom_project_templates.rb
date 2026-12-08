# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Custom project templates (JavaScript fixtures)', type: :request,
  feature_category: :source_code_management do
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group) }

  before_all do
    # Names are pinned because templates are sorted by name.
    (1..3).each { |n| create(:project, :public, namespace: group, name: "Template #{n}") }
  end

  before do
    stub_ee_application_setting(custom_project_templates_group_id: group.id)
    stub_licensed_features(custom_project_templates: true)
    allow(Kaminari.config).to receive(:default_per_page).and_return(2)

    sign_in(user)
  end

  it 'ee/projects/custom_project_templates/new_project.html' do
    get new_project_path

    expect(response).to be_successful
  end

  it 'ee/projects/custom_project_templates/instance_templates_page_1.html' do
    get user_available_project_templates_path(user.username), xhr: true

    expect(response).to be_successful
  end

  it 'ee/projects/custom_project_templates/instance_templates_page_2.html' do
    get user_available_project_templates_path(user.username, page: 2), xhr: true

    expect(response).to be_successful
  end
end
