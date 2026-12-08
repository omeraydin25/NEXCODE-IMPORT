# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projects/no_repo', feature_category: :groups_and_projects do
  let_it_be(:user) { build_stubbed(:user) }
  let(:project) { build_stubbed(:project) }
  let(:can_remove_project) { true }

  before do
    allow(view).to receive_messages(current_user: user, can?: false)
    allow(view).to receive(:can?).with(user, :remove_project, project).and_return(can_remove_project)
    assign(:project, project)
    stub_template 'projects/_home_panel.html.haml' => '%h1{ data: { testid: "home-panel-stub" } }'
  end

  it 'renders the project home panel as the page heading' do
    render

    expect(rendered).to have_css('h1[data-testid="home-panel-stub"]')
    expect(rendered).to have_css('h1', count: 1)
    expect(rendered).to have_css('h2', text: _('No repository'))
  end

  describe 'create and import buttons' do
    let(:can_create_repository) { false }
    let(:can_import_repository) { false }

    before do
      allow(view).to receive(:can?).with(user, :create_repository, project).and_return(can_create_repository)
      allow(view).to receive(:can?).with(user, :admin_project, project).and_return(can_import_repository)

      render
    end

    context 'when the user can create and import a repository' do
      let(:can_create_repository) { true }
      let(:can_import_repository) { true }

      it 'renders both buttons and the explanation', :aggregate_failures do
        expect(rendered).to have_link(_('Create empty repository'), href: project_repository_path(project))
        expect(rendered).to have_link(_('Import repository'), href: new_project_import_path(project))
        expect(rendered).to have_text(
          _('This means you cannot push code until you create an empty repository or import an existing one.')
        )
      end
    end

    context 'when the user can only create a repository' do
      let(:can_create_repository) { true }

      it 'renders only the create button', :aggregate_failures do
        expect(rendered).to have_link(_('Create empty repository'))
        expect(rendered).not_to have_link(_('Import repository'))
        expect(rendered).not_to have_text(_('You do not have permission to create or import a repository.'))
      end
    end

    context 'when the user can only import a repository' do
      let(:can_import_repository) { true }

      it 'renders only the import button', :aggregate_failures do
        expect(rendered).not_to have_link(_('Create empty repository'))
        expect(rendered).to have_link(_('Import repository'))
        expect(rendered).not_to have_text(_('You do not have permission to create or import a repository.'))
      end
    end

    context 'when the user can neither create nor import a repository' do
      it 'renders no buttons and the permission message', :aggregate_failures do
        expect(rendered).not_to have_link(_('Create empty repository'))
        expect(rendered).not_to have_link(_('Import repository'))
        expect(rendered).to have_text(_('You do not have permission to create or import a repository.'))
      end
    end
  end

  def delete_button
    Nokogiri::HTML(rendered).at_css('#js-project-delete-button')
  end

  context 'when the user can remove the project' do
    it 'renders the delete project button' do
      render

      expect(delete_button).to be_present
      expect(delete_button['data-button-text']).to eq(_('Delete project'))
      expect(delete_button['data-form-path']).to eq(project_path(project))
      expect(delete_button['data-confirm-phrase']).to eq(project.full_path)
      expect(delete_button['data-trigger-delete-location']).to eq('no_repository')
      expect(delete_button['data-button-category']).to eq('tertiary')
    end

    it 'does not render the legacy confirm dialog' do
      render

      expect(rendered).not_to have_css('[data-confirm]')
    end

    context 'when the project is scheduled for deletion' do
      before do
        allow(project).to receive_messages(
          self_deletion_scheduled?: true,
          scheduled_for_deletion_in_hierarchy_chain?: true
        )
      end

      it 'renders the delete permanently button' do
        render

        expect(delete_button['data-button-text']).to eq(s_('ProjectSettings|Delete permanently'))
        expect(delete_button['data-form-path']).to eq(project_path(project, permanently_delete: true))
      end
    end

    context 'when an ancestor is scheduled for deletion' do
      before do
        allow(project).to receive_messages(
          self_deletion_scheduled?: false,
          scheduled_for_deletion_in_hierarchy_chain?: true
        )
      end

      it 'does not render the delete project button' do
        render

        expect(delete_button).to be_nil
      end
    end
  end

  context 'when the user cannot remove the project' do
    let(:can_remove_project) { false }

    it 'does not render the delete project button' do
      render

      expect(delete_button).to be_nil
    end
  end
end
