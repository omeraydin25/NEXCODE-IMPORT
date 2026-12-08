# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'User creates a merge request', :js, feature_category: :code_review_workflow do
  include ProjectForksHelper
  include ListboxHelpers

  shared_examples 'creates a merge request' do
    specify do
      visit(project_new_merge_request_path(project))

      compare_source_and_target('fix', 'feature')

      page.within('.merge-request-form') do
        expect(page.find('#merge_request_description')['placeholder']).to eq 'Describe the goal of the changes and what reviewers should be aware of.'
      end

      fill_in('Title', with: title)
      click_button('Create merge request')

      page.within('.merge-request') do
        expect(page).to have_content(title)
      end
    end
  end

  shared_examples 'renders not found' do
    specify do
      visit project_new_merge_request_path(project)

      expect(page).to have_title('Not Found')
      expect(page).to have_content('Page not found')
    end
  end

  context 'when user is a direct project member' do
    let_it_be(:project) { create(:project, :repository) }
    let_it_be(:user) { create(:user) }

    let(:title) { 'Some feature' }

    before do
      project.add_maintainer(user)
      sign_in(user)
    end

    it_behaves_like 'creates a merge request'

    context 'with XSS branch name' do
      before do
        project.repository.create_branch("<img/src='x'/onerror=alert('oops')>", 'master')
      end

      it 'does not execute the suspicious branch name' do
        visit(project_new_merge_request_path(project))

        compare_source_and_target("<img/src='x'/onerror=alert('oops')>", 'feature')

        expect { page.driver.browser.switch_to.alert }.to raise_error(Selenium::WebDriver::Error::NoSuchAlertError)
      end
    end

    context 'with a recent push', :use_clean_rails_memory_store_caching do
      before do
        event = create(:push_event, project: project, author: user)
        create(:push_event_payload, event: event, ref: 'feature', action: :created)

        Users::LastPushEventService.new(user).cache_last_push_event(event)
      end

      it 'opens the new merge request page from the push banner' do
        visit project_tree_path(project, 'master')

        expect(page).to have_content 'You pushed to feature'

        click_link 'Create merge request'

        expect(page).to have_current_path(project_new_merge_request_path(project), ignore_query: true)
        expect(page).to have_content 'From feature into master'
      end
    end

    context 'to a forked project' do
      let(:forked_project) { fork_project(project, user, namespace: user.namespace, repository: true) }

      it 'creates a merge request', :sidekiq_might_not_need_inline do
        visit(project_new_merge_request_path(forked_project))

        expect(page).to have_content('Source branch').and have_content('Target branch')
        expect(find('#merge_request_target_project_id', visible: false).value).to eq(project.id.to_s)

        click_button('Compare branches and continue')

        expect(page).to have_content('You must select source and target branch')

        select_project('.js-source-project', forked_project)
        select_project('.js-target-project', project)
        select_branch('.js-source-branch', 'fix')

        click_button('Compare branches and continue')

        expect(page).to have_text _('New merge request')

        page.within('form#new_merge_request') do
          fill_in('Title', with: title)
        end

        expect(find('.js-assignee-search')['data-project-id']).to eq(project.id.to_s)
        find('.js-assignee-search').click

        page.within('.dropdown-menu-user') do
          expect(page).to have_content('Unassigned')
                      .and have_content(user.name)
                      .and have_content(project.users.first.name)
        end
        find('.js-assignee-search').click

        click_button('Create merge request')

        expect(page).to have_content(title).and have_content("requested to merge #{forked_project.full_path}:fix into master")
      end
    end
  end

  context 'when user is an inherited member from the group' do
    let_it_be(:group) { create(:group, :public) }

    let(:user) { create(:user) }

    context 'when project is public and merge requests are private' do
      let_it_be(:project) do
        create(
          :project,
          :public,
          :repository,
          group: group,
          merge_requests_access_level: ProjectFeature::DISABLED
        )
      end

      context 'and user is a guest' do
        before do
          group.add_guest(user)
          sign_in(user)
        end

        it_behaves_like 'renders not found'
      end
    end

    context 'when project is private' do
      let_it_be(:project) { create(:project, :private, :repository, group: group) }

      context 'and user is a guest' do
        before do
          group.add_guest(user)
          sign_in(user)
        end

        it_behaves_like 'renders not found'
      end
    end
  end

  context 'when source and target both have a commit with the same content' do
    let_it_be(:project) { create(:project, :repository) }
    let_it_be(:user) { create(:user) }

    let(:title) { 'Some feature' }

    before do
      project.add_maintainer(user)
      sign_in(user)

      # create a commit with identical content on source and target
      project.repository.create_file(user, 'bbb.txt', 'zzzz', message: 'Commit on target', branch_name: 'feature')
      project.repository.create_file(user, 'bbb.txt', 'zzzz', message: 'Commit on src', branch_name: 'fix')
    end

    it "contains the correct changes count", :sidekiq_inline do
      visit(project_new_merge_request_path(project))

      compare_source_and_target('fix', 'feature')

      fill_in('Title', with: title)
      click_button('Create merge request')

      page.within('.diffs-tab') do
        expect(page).to have_content('Changes 2')
      end

      click_on 'Changes'
      wait_for_requests

      page.within('.diffs-tab') do
        expect(page).to have_content('Changes 2')
      end
    end
  end

  context 'when the source branch conflicts with the target branch' do
    let_it_be(:project) { create(:project, :public, :repository) }
    let_it_be(:user) { create(:user, maintainer_of: project) }

    it 'creates the merge request' do
      sign_in(user)
      visit project_new_merge_request_path(project,
        merge_request: { target_branch: 'master', source_branch: 'feature_conflict' })

      fill_in 'merge_request_title', with: 'Test'
      click_button 'Create merge request'

      expect(page).to have_button('Close merge request')
    end
  end

  context 'with an assignee, a milestone and labels' do
    before do
      stub_licensed_features(multiple_merge_request_assignees: false)
    end

    shared_examples 'a creatable merge request with visible selected labels' do
      include WaitForRequests

      it 'creates new merge request' do
        find_by_testid('assignee-ids-dropdown-toggle').click
        page.within '.dropdown-menu-user' do
          click_link user2.name
        end

        expect(find('input[name="merge_request[assignee_ids][]"]', visible: false).value).to match(user2.id.to_s)
        within_testid('assignee-ids-dropdown-toggle') do
          expect(page).to have_content user2.name
        end

        click_link 'Assign to me'

        expect(find('input[name="merge_request[assignee_ids][]"]', visible: false).value).to match(user.id.to_s)
        within_testid('assignee-ids-dropdown-toggle') do
          expect(page).to have_content user.name
        end

        click_button 'Select milestone'
        click_button milestone.title
        expect(find('input[name="merge_request[milestone_id]"]', visible: false).value).to match(milestone.id.to_s)
        expect(page).to have_button milestone.title

        click_button _('Select label')
        wait_for_all_requests
        within_testid('sidebar-labels') do
          click_button label.title
          click_button label2.title
          click_button _('Close')
          wait_for_requests
          within_testid('embedded-labels-list') do
            expect(page).to have_content(label.title)
            expect(page).to have_content(label2.title)
          end
        end

        click_button 'Create merge request'

        page.within '.issuable-sidebar' do
          page.within '.assignee' do
            expect(page).to have_content user.name
          end

          page.within '.milestone' do
            expect(page).to have_content milestone.title
          end

          page.within '.labels' do
            expect(page).to have_content label.title
            expect(page).to have_content label2.title
          end
        end
      end
    end

    # Only meaningful when the target is not the default target of the page.
    shared_examples 'updates the branches when selecting a new target project' do
      include WaitForRequests

      it 'updates the branches when selecting a new target project' do
        target_project_member = target_project.first_owner
        ::Branches::CreateService.new(target_project, target_project_member)
          .execute('a-brand-new-branch-to-test', 'master')

        visit project_new_merge_request_path(source_project)

        find('.js-source-branch').click
        select_listbox_item('master')

        first('.js-target-project').click
        select_listbox_item(target_project.full_path)

        wait_for_requests

        first('.js-target-branch').click

        find('.gl-listbox-search-input').set('a-brand-new-branch-to-test')

        wait_for_requests

        expect_listbox_item('a-brand-new-branch-to-test')
      end
    end

    context 'for a non-fork merge request' do
      include_context 'merge request create context'
      it_behaves_like 'a creatable merge request with visible selected labels'
    end

    context 'from a forked project' do
      # The shared context defines both projects, so the fork `let`s must come after it.
      include_context 'merge request create context'

      let(:canonical_project) { create(:project, :public, :repository) }

      let(:source_project) do
        fork_project(canonical_project, user,
          repository: true,
          namespace: user.namespace)
      end

      context 'to the canonical project' do
        let(:target_project) { canonical_project }

        it_behaves_like 'a creatable merge request with visible selected labels'
      end

      context 'to another forked project' do
        let(:target_project) do
          fork_project(canonical_project, user,
            repository: true,
            namespace: user.namespace)
        end

        it_behaves_like 'a creatable merge request with visible selected labels'
        it_behaves_like 'updates the branches when selecting a new target project'
      end
    end
  end

  context 'when filtering the source project' do
    let_it_be(:project) { create(:project, :public, :repository) }
    let_it_be(:user) { create(:user, maintainer_of: project) }

    it 'shows only the projects that match the search' do
      sign_in(user)
      visit project_new_merge_request_path(project,
        merge_request: { source_project_id: project.id, target_project_id: project.id })

      find('.js-source-project').click

      find('.gl-listbox-search-input').set('no-project-matches-this')
      expect(first('.merge-request-select .gl-new-dropdown-panel')).to have_no_content(project.full_path)

      find('.gl-listbox-search-input').set(project.path)
      expect_listbox_item(project.full_path)
    end
  end

  private

  def compare_source_and_target(source_branch, target_branch)
    select_branch('.js-source-branch', source_branch)
    select_branch('.js-target-branch', target_branch)

    click_button('Compare branches')
  end

  def select_project(selector, project)
    first(selector).click

    wait_for_requests

    find('.gl-listbox-search-input').set(project.full_path)
    select_listbox_item(project.full_path)
  end

  def select_branch(selector, branch)
    first(selector).click

    wait_for_requests

    find('.gl-listbox-search-input').set(branch)
    select_listbox_item(branch, exact_text: true)
  end
end
