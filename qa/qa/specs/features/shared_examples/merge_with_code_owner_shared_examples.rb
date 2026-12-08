# frozen_string_literal: true

module QA
  RSpec.shared_examples 'code owner merge request' do
    let(:branch_name) { 'new-branch' }

    it 'is approved and merged' do
      # Require one approval from any eligible user on any branch
      # This will confirm that this type of unrestricted approval is
      # also satisfied when a code owner grants approval
      Page::Project::Menu.perform(&:go_to_merge_request_settings)
      Page::Project::Settings::MergeRequest.perform do |settings|
        settings.set_default_number_of_approvals_required(1)
      end

      create(:commit, project: project, commit_message: 'Add CODEOWNERS', actions: [
        {
          action: 'create',
          file_path: 'CODEOWNERS',
          content: <<~CONTENT
            README.md @#{codeowner}
          CONTENT
        }
      ])

      # Require approval from code owners on the default branch
      protected_branch = create(:protected_branch,
        project: project,
        branch_name: project.default_branch,
        new_branch: false,
        require_code_owner_approval: true)

      protected_branch.set_require_code_owner_approval

      create(:commit,
        project: project,
        branch: branch_name,
        start_branch: project.default_branch,
        commit_message: 'Update README.md', actions: [
          { action: 'update', file_path: 'README.md', content: 'Updated' }
        ])

      merge_request = Resource::MergeRequest.fabricate! do |merge_request|
        merge_request.project = project
        merge_request.target_new_branch = false
        merge_request.source_branch = branch_name
        merge_request.no_preparation = true
      end

      Flow::Login.while_signed_in(as: approver) do
        merge_request.visit!

        Page::MergeRequest::Show.perform do |merge_request|
          expect(merge_request.approvals_required_from).to include('Code Owners')

          merge_request.wait_for_merge_checks_to_finish
          expect(merge_request).not_to be_mergeable

          merge_request.click_approve
          merge_request.merge!

          expect(merge_request).to be_merged
        end
      end
    end
  end
end
