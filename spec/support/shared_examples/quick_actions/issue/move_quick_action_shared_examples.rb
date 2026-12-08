# frozen_string_literal: true

RSpec.shared_examples 'move quick action' do
  before do
    allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(262)
  end

  context 'move the issue to another project' do
    let(:target_project) { create(:project, :public) }

    context 'when the project is valid but the user not authorized' do
      let(:project_unauthorized) { create(:project, :public) }

      it 'does not move the issue' do
        fill_in('Add a reply', with: "/move #{project_unauthorized.full_path}")
        click_button 'Comment'

        expect(page).to have_content "Unable to move. Insufficient permissions"
        expect(issue.reload).to be_open
      end
    end

    context 'when the user issues multiple commands' do
      let(:milestone) { create(:milestone, title: '1.0', project: project) }
      let(:bug)      { create(:label, project: project, title: 'bug') }
      let(:wontfix)  { create(:label, project: project, title: 'wontfix') }

      let!(:target_milestone) { create(:milestone, title: '1.0', project: target_project) }

      before do
        target_project.add_maintainer(user)
      end

      # Issues::UpdateService applies the other updates before moving whatever the
      # command order, so one order is enough here.
      it 'applies the commands to issues in both projects, target and source' do
        fill_in('Add a reply', with: "/move #{target_project.full_path}\n\n/label ~#{bug.title} ~#{wontfix.title}\n\n/milestone %\"#{milestone.title}\"")
        click_button 'Comment'

        expect(page).to have_content "Moved this item to #{target_project.full_path}."
        expect(issue.reload).to be_closed

        visit project_issue_path(target_project, issue.moved_to)

        expect(page).to have_content 'bug'
        expect(page).to have_content 'wontfix'
        expect(page).to have_content '1.0'

        visit project_issue_path(project, issue)
        expect(page).to have_content 'Closed'
        expect(page).to have_content 'bug'
        expect(page).to have_content 'wontfix'
        expect(page).to have_content '1.0'
      end
    end

    context 'when editing comments' do
      let(:target_project) { create(:project, :public) }

      before do
        target_project.add_maintainer(user)
      end

      it 'moves the issue after quickcommand note was updated' do
        # misspelled quick action
        fill_in('Add a reply', with: "test note.\n/mvoe #{target_project.full_path}")
        click_button 'Comment'
        # Wait for the comment mutation to resolve before asserting on the note.
        # issue.reload` does not wait, so it starts searching instantly
        expect(page).to have_field('Add a reply', with: '')

        expect(issue.reload).not_to be_closed

        within('li.note', text: "/mvoe #{target_project.full_path}") do
          click_button 'Edit comment'
          fill_in('Edit comment', with: "test note.\n/move #{target_project.full_path}")
          click_button 'Save comment'
        end

        expect(page).to have_content 'test note.'
        # The note is updated optimistically, so wait for the command to be
        # stripped (the real mutation completed and applied /move) before
        # asserting on the move, to avoid racing the in-flight request.
        expect(page).not_to have_content "/move #{target_project.full_path}"
        expect(issue.reload).to be_closed

        visit project_issue_path(target_project, issue.moved_to)

        expect(page).to have_content issue.title
      end
    end
  end
end
