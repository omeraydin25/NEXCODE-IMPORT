# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/integrations/gitlab_slack_application/_slack_integration_form.html.haml', feature_category: :integrations do
  let_it_be(:user) { build_stubbed(:user) }

  before do
    allow(view).to receive(:current_user).and_return(user)
    stub_application_setting(slack_app_id: 'A12345')
  end

  subject(:rendered_form) do
    render partial: 'shared/integrations/gitlab_slack_application/slack_integration_form',
      locals: { integration: integration }

    rendered
  end

  shared_examples 'a Remove button for users who can delete the integration' do
    it 'shows the Remove button with delete_integration' do
      stub_ability(user, parent, delete_integration: true)

      expect(rendered_form).to have_css('.destroy-button-container')
    end

    it 'hides the Remove button without delete_integration' do
      stub_ability(user, parent, delete_integration: false)

      expect(rendered_form).to have_no_css('.destroy-button-container')
    end
  end

  context 'with a project-level integration' do
    let_it_be(:parent) { build_stubbed(:project) }
    let_it_be(:integration) do
      build_stubbed(:gitlab_slack_application_integration, project: parent,
        slack_integration: build_stubbed(:slack_integration))
    end

    it_behaves_like 'a Remove button for users who can delete the integration'
  end

  context 'with a group-level integration' do
    let_it_be(:parent) { build_stubbed(:group) }
    let_it_be(:integration) do
      build_stubbed(:gitlab_slack_application_integration, :group, group: parent,
        slack_integration: build_stubbed(:slack_integration))
    end

    it_behaves_like 'a Remove button for users who can delete the integration'
  end

  # The instance-level page is admin-only and has no parent to check.
  context 'with an instance-level integration' do
    let_it_be(:integration) do
      build_stubbed(:gitlab_slack_application_integration, :instance,
        slack_integration: build_stubbed(:slack_integration))
    end

    it 'shows the Remove button' do
      expect(rendered_form).to have_css('.destroy-button-container')
    end
  end
end
