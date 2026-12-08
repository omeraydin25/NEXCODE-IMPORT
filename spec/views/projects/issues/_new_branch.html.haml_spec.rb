# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projects/issues/_new_branch', feature_category: :incident_management do
  let(:user) { build_stubbed(:user) }
  let(:project) { build_stubbed(:project) }
  let(:issue) { build_stubbed(:incident, project: project) }

  before do
    assign(:project, project)
    assign(:issue, issue)

    allow(view).to receive(:current_user).and_return(user)
    allow(view).to receive(:can?).with(user, :push_code, project).and_return(true)
    allow(view).to receive(:can?).with(user, :create_merge_request_in, project).and_return(true)
    allow(project).to receive(:default_branch).and_return('main')
  end

  it 'gives the create merge request dropdown toggle an accessible name' do
    render

    expect(rendered).to have_button(_('More options'), class: 'create-merge-request-dropdown-toggle', exact: true)
  end
end
