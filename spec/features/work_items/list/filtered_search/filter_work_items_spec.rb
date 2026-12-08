# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Filter work items', :js, feature_category: :planning_views do
  include FilteredSearchHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:user2) { create(:user) }

  let_it_be(:bug_label) { create(:label, project: project, title: 'bug') }
  let_it_be(:caps_sensitive_label) { create(:label, project: project, title: 'CaPs') }
  let_it_be(:multiple_words_label) { create(:label, project: project, title: "Two words") }
  let_it_be(:milestone, freeze: false) { create(:milestone, title: "8", project: project, start_date: 2.days.ago) }

  def expect_no_issues_list
    expect(page).to have_no_selector('.issue')
  end

  # @note Creating an issue while the list's count request holds a savepoint on the shared connection drops its
  #   search data, so wait until the page shows the count and rows first.
  #   See https://gitlab.com/gitlab-org/quality/test-failure-issues/-/work_items/46152
  def create_issue_after_page_load(**attributes)
    open_count = project.issues.opened.count
    expect(page).to have_content("#{open_count} items")
    expect(page).to have_work_item_count(open_count)

    create(:issue, project: project, author: user, **attributes)
  end

  before_all do
    project.add_maintainer(user)

    create(:issue, project: project, author: user2, title: "Bug report 1")
    create(:issue, project: project, author: user2, title: "Bug report 2")

    create(:issue, project: project, author: user,  title: "issue by assignee", milestone: milestone, assignees: [user])
    create(:issue, project: project, author: user,  title: "issue by assignee with searchTerm", milestone: milestone,
      assignees: [user])

    create(:labeled_issue,
      title: "Bug 2",
      project: project,
      milestone: milestone,
      author: user,
      assignees: [user],
      labels: [bug_label])

    create(:labeled_issue,
      title: "issue by assignee with searchTerm and label",
      project: project,
      milestone: milestone,
      author: user,
      assignees: [user],
      labels: [caps_sensitive_label])

    create(:labeled_issue,
      title: "Bug report foo was possible",
      project: project,
      milestone: milestone,
      author: user,
      assignees: [user],
      labels: [bug_label, caps_sensitive_label])

    create(:labeled_issue, title: "Issue with multiple words label", project: project, labels: [multiple_words_label])
  end

  before do
    sign_in(user)
    visit project_work_items_path(project)
  end

  it 'filters by all available tokens' do
    search_term = 'issue'
    select_tokens 'Assignee', '=', user.username, 'Author', '=', user.username, 'Label', '=',
      caps_sensitive_label.title, 'Milestone', '=', milestone.title
    send_keys search_term, :enter, :enter

    expect_assignee_token(user.name)
    expect_author_token(user.name)
    expect_label_token(caps_sensitive_label.title)
    expect_milestone_token(milestone.title)
    expect(page).to have_work_item_count(1)
    expect_search_term(search_term)
  end

  describe 'filter by reviewer' do
    it 'does not allow filtering by reviewer' do
      click_filtered_search_bar

      expect(page).not_to have_button('Reviewer')
    end
  end

  describe 'filter issues by label' do
    context 'issue label clicked' do
      it 'filters and displays in search bar' do
        click_link multiple_words_label.title

        expect(page).to have_work_item_count(1)
        expect_label_token(multiple_words_label.title)
        expect_empty_search_term
      end
    end
  end

  describe 'filter issues by type' do
    it 'shows tickets in the list and filters by ticket type' do
      support_bot = create(:support_bot)
      ticket = create(:issue, :ticket, project: project, author: support_bot,
        external_author: 'user@example.com', title: 'Ticket from customer')

      select_tokens 'Type', '=', 'Ticket', submit: true

      expect_type_token('Ticket')
      expect(page).to have_work_item_count(1)
      expect(page).to have_content(ticket.title)
      expect_empty_search_term
    end
  end

  describe 'filter issues by text' do
    context 'only text' do
      it 'filters issues by searched text' do
        search = 'Bug'
        submit_search_term(search)

        expect(page).to have_work_item_count(4)
        expect_search_term(search)
      end

      it 'filters issues by multiple searched text' do
        search = 'Bug report'
        submit_search_term(search)

        expect(page).to have_work_item_count(3)
        expect_search_term(search)
      end

      it 'filters issues by case insensitive searched text' do
        search = 'bug report'
        submit_search_term(search)

        expect(page).to have_work_item_count(3)
        expect_search_term(search)
      end

      it 'filters issues by searched text containing single quotes' do
        issue = create_issue_after_page_load(title: "issue with 'single quotes'")

        search = 'single quotes'
        submit_search_term "'#{search}'"

        expect(page).to have_work_item_count(1)
        expect_search_term(search)
        expect(page).to have_content(issue.title)
      end

      it 'filters issues by searched text containing double quotes' do
        issue = create_issue_after_page_load(title: "issue with \"double quotes\"")

        search = 'double quotes'
        submit_search_term "\"#{search}\""

        expect(page).to have_work_item_count(1)
        expect_search_term(search)
        expect(page).to have_content(issue.title)
      end

      it 'does not show any issues' do
        search = 'testing'
        submit_search_term(search)

        expect_no_issues_list
        expect_search_term(search)
      end

      it 'filters issues by issue reference' do
        search = '#1'
        submit_search_term(search)

        expect(page).to have_work_item_count(1)
        expect_search_term(search)
      end
    end

    context 'searched text with other filters' do
      it 'filters issues by searched text, author, text, assignee, text, label1, text, label2, text, milestone ' \
        'and text' do
        click_filtered_search_bar
        send_keys 'bug', :enter
        select_tokens 'Author', '=', user.username
        send_keys 'report', :enter
        select_tokens 'Label', '=', bug_label.title
        select_tokens 'Label', '=', caps_sensitive_label.title
        select_tokens 'Milestone', '=', milestone.title
        send_keys 'foo', :enter, :enter

        expect(page).to have_work_item_count(1)
        expect_search_term('bug report foo')
      end
    end
  end

  context 'URL has a trailing slash' do
    before do
      visit "#{project_work_items_path(project)}/"
    end

    it 'milestone dropdown loads milestones' do
      select_tokens 'Milestone', '='

      # Expect None, Any, Upcoming, Started, 8
      expect_suggestion_count 5
    end

    it 'label dropdown load labels' do
      select_tokens 'Label', '='

      # Dropdown shows None, Any, and 3 labels
      expect_suggestion_count 5
    end
  end
end
