# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projects/empty', feature_category: :groups_and_projects do
  let(:user) { build(:user) }
  let(:project) do
    ProjectPresenter.new(
      build_stubbed(:project, :empty_repo, statistics: build(:project_statistics)), current_user: user
    )
  end

  before do
    allow(view).to receive_messages(can?: false, current_user: user)
    allow(project).to receive_messages(can_current_user_push_to_default_branch?: false, mirror?: true)
    assign(:project, project)
  end

  context 'when the project is a pull mirror and the user cannot push' do
    it 'says the files come from the mirror', :aggregate_failures do
      render

      expect(rendered).to have_text('Files appear here after the pull mirror updates from its source.')
      expect(rendered).to have_no_link('Who can add the first files?')
    end
  end
end
