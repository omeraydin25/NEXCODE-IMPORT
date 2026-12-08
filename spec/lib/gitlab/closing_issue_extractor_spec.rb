# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::ClosingIssueExtractor do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be_with_reload(:project2) { create(:project) }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:issue2) { create(:issue, project: project2) }
  let_it_be(:group_work_item) { create(:work_item, :group_level, namespace: group) }

  let(:reference) { issue.to_reference }
  let(:cross_reference) { issue2.to_reference(project) }

  subject { described_class.new(project, project.creator) }

  before_all do
    project.add_developer(project.creator)
    project.add_developer(project2.creator)
    project2.add_maintainer(project.creator)
    group.add_developer(project.creator)
  end

  describe "#closed_by_message" do
    context 'with a single reference' do
      where(:message_template) do
        [
          ["Awesome commit (Closes %s)"],
          ["Awesome commit (Closes: %s)"],
          ["Awesome commit (closes %s)"],
          ["Awesome commit (closes: %s)"],
          ["Closed %s"],
          ["closed %s"],
          ["closed: %s"],
          ["Closing %s"],
          ["Closing: %s"],
          ["closing %s"],
          ["closing: %s"],
          ["Close %s"],
          ["Close: %s"],
          ["close %s"],
          ["close: %s"],
          ["Awesome commit (Fixes %s)"],
          ["Awesome commit (fixes: %s)"],
          ["Awesome commit (fixes %s)"],
          ["Awesome commit (Fixes: %s)"],
          ["Fixed %s"],
          ["Fixed: %s"],
          ["fixed %s"],
          ["fixed: %s"],
          ["Fixing %s"],
          ["Fixing: %s"],
          ["fixing %s"],
          ["fixing: %s"],
          ["Fix %s"],
          ["Fix: %s"],
          ["fix %s"],
          ["fix: %s"],
          ["Awesome commit (Resolves %s)"],
          ["Awesome commit (Resolves: %s)"],
          ["Awesome commit (resolves %s)"],
          ["Awesome commit (resolves: %s)"],
          ["Resolved %s"],
          ["Resolved: %s"],
          ["resolved %s"],
          ["resolved: %s"],
          ["Resolving %s"],
          ["Resolving: %s"],
          ["resolving %s"],
          ["resolving: %s"],
          ["Resolve %s"],
          ["Resolve: %s"],
          ["resolve %s"],
          ["resolve: %s"],
          ["Implement: %s"],
          ["Implements: %s"],
          ["Implemented: %s"],
          ["Implementing: %s"],
          ["implement: %s"],
          ["implements: %s"],
          ["implemented: %s"],
          ["implementing: %s"]
        ]
      end

      with_them do
        it 'extracts the referenced issue' do
          message = format(message_template, reference)
          expect(subject.closed_by_message(message)).to eq([issue])
        end
      end

      context 'with an external issue tracker reference' do
        let_it_be_with_reload(:jira_project) { create(:project, :with_jira_integration, name: 'JIRA_EXT1') }

        let(:jira_issue) { ExternalIssue.new("#{jira_project.name}-1", project: jira_project) }
        let(:message) { "Resolve #{jira_issue.to_reference}" }

        subject { described_class.new(jira_project, jira_project.creator) }

        it 'extracts the referenced issue' do
          expect(subject.closed_by_message(message)).to eq([jira_issue])
        end

        it 'extracts the referenced issue even if GitLab issues are disabled for the project' do
          jira_project.update!(issues_enabled: false)

          expect(subject.closed_by_message(message)).to eq([jira_issue])
        end
      end
    end

    context "with a cross-project reference" do
      it 'extracts the cross-project issue reference' do
        message = "Closes #{cross_reference}"
        expect(subject.closed_by_message(message)).to eq([issue2])
      end
    end

    context "with a cross-project URL" do
      it 'extracts the cross-project issue URL' do
        message = "Closes #{::Gitlab::UrlBuilder.instance.issue_url(issue2)}"
        expect(subject.closed_by_message(message)).to eq([issue2])
      end

      context 'when multiple references are used for the same issue (also as work item)' do
        it 'only returns the same issue once' do
          message =
            "Closes #{::Gitlab::UrlBuilder.instance.issue_url(issue2)} " \
            "Closes #{urls.project_work_item_url(issue2.project, issue2)}"
          expect(subject.closed_by_message(message).map(&:id)).to contain_exactly(issue2.id)
        end
      end
    end

    context "with a cross-project fork reference" do
      let(:forked_project) { Projects::ForkService.new(project, project2.creator).execute[:project] }
      let(:fork_cross_reference) { issue.to_reference(forked_project) }

      subject { described_class.new(forked_project, forked_project.creator) }

      it 'does not extract issues from the source project' do
        message = "Closes #{fork_cross_reference}"
        expect(subject.closed_by_message(message)).to be_empty
      end
    end

    context 'when target project has autoclose issues disabled' do
      before do
        project2.update!(autoclose_referenced_issues: false)
      end

      it 'still includes the issue reference' do
        message = "Closes #{cross_reference}"
        expect(subject.closed_by_message(message)).to contain_exactly(issue2)
      end
    end

    context 'when target project has issues disabled' do
      before do
        project2.update!(issues_enabled: false)
      end

      it 'omits the issue reference' do
        message = "Closes #{cross_reference}"
        expect(subject.closed_by_message(message)).to be_empty
      end
    end

    context "with an invalid URL" do
      it 'does not extract issues from an invalid URL' do
        message = "Closes https://google.com#{::Gitlab::UrlBuilder.instance.issue_path(issue2)}"
        expect(subject.closed_by_message(message)).to eq([])
      end
    end

    context "with an invalid keyword such as suffix insted of fix" do
      it 'does not extract issues with an invalid keyword' do
        message = "suffix #{reference}"
        expect(subject.closed_by_message(message)).to eq([])
      end
    end

    context 'with a negated keyword' do
      before do
        project.project_setting.update!(ignore_negated_closing_keywords: true)
      end

      where(:message_template) do
        [
          ["Does not close %s"],
          ["Not fixing %s"],
          ["This does NOT resolve %s"],
          ["This DOESN'T close %s"],
          ["NEVER closes %s"],
          ["CANNOT fix %s"],
          ["This doesn't close %s"],
          ["This doesn’t close %s"],
          ["This won't fix %s"],
          ["This can't resolve: %s"],
          ["This cannot fix %s"],
          ["Cannot implement %s"],
          ["This will never close %s"],
          ["Never closes %s"],
          ["This wrapped line does not\nclose %s"],
          ["This does not  close %s"],
          ["This doesn't\tclose %s"],
          ["- This list item does not\n  close %s"],
          ["This wrapped line does not\r\nclose %s"],
          ["#{'é' * 50} doesn't close %s"]
        ]
      end

      with_them do
        it 'does not extract the referenced issue' do
          message = format(message_template, reference)
          expect(subject.closed_by_message(message)).to be_empty
        end

        context 'when the ignore_negated_issue_closing_keywords feature flag is disabled' do
          before do
            stub_feature_flags(ignore_negated_issue_closing_keywords: false)
          end

          it 'extracts the referenced issue' do
            message = format(message_template, reference)
            expect(subject.closed_by_message(message)).to eq([issue])
          end
        end
      end

      context 'when the project setting is disabled' do
        before do
          project.project_setting.update!(ignore_negated_closing_keywords: false)
        end

        it 'extracts the referenced issue' do
          message = "This doesn't close #{reference}"

          expect(subject.closed_by_message(message)).to eq([issue])
        end
      end

      it 'ignores a negated keyword in a binary-encoded message' do
        message = "Caf\u00E9 doesn't close #{reference}".b

        expect(subject.closed_by_message(message)).to be_empty
      end

      it 'ignores a negated keyword with a curly apostrophe in a binary-encoded message' do
        message = "Caf\u00E9 doesn\u2019t close #{reference}".b

        expect(subject.closed_by_message(message)).to be_empty
      end
    end

    context 'with a negation that does not apply to the keyword' do
      before do
        project.project_setting.update!(ignore_negated_closing_keywords: true)
      end

      where(:message_template) do
        [
          ["Not only fixes %s but also adds a spec"],
          ["This is not a refactor, it fixes %s"],
          ["It does not work without this. Fixes %s"],
          ["Why not?\nCloses %s"],
          ["It should not\n\nCloses %s"],
          ["It should not\r\n\r\nCloses %s"],
          ["Untie the knot fixes %s"],
          ["Section n-t closes %s"],
          ["Whenever closing %s"]
        ]
      end

      with_them do
        it 'extracts the referenced issue' do
          message = format(message_template, reference)
          expect(subject.closed_by_message(message)).to eq([issue])
        end
      end
    end

    context 'with a binary-encoded message' do
      it 'extracts the referenced issue' do
        message = "Caf\u00E9: closes #{reference}".b

        expect(subject.closed_by_message(message)).to eq([issue])
      end
    end

    context 'with negated and non-negated keywords in the same message' do
      let_it_be(:other_issue) { create(:issue, project: project) }

      before do
        project.project_setting.update!(ignore_negated_closing_keywords: true)
      end

      it 'extracts only the issue with the non-negated keyword' do
        message = "Closes #{reference} and doesn't close #{other_issue.to_reference}"

        expect(subject.closed_by_message(message)).to eq([issue])
      end

      it 'ignores every reference that follows a negated keyword' do
        message = "Doesn't close #{reference}, #{other_issue.to_reference}"

        expect(subject.closed_by_message(message)).to be_empty
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ignore_negated_issue_closing_keywords: false)
        end

        it 'extracts both references' do
          message = "Closes #{reference} and doesn't close #{other_issue.to_reference}"

          expect(subject.closed_by_message(message)).to match_array([issue, other_issue])
        end
      end

      context 'when the project setting is disabled' do
        before do
          project.project_setting.update!(ignore_negated_closing_keywords: false)
        end

        it 'extracts both references' do
          message = "Closes #{reference} and doesn't close #{other_issue.to_reference}"

          expect(subject.closed_by_message(message)).to match_array([issue, other_issue])
        end
      end
    end

    context 'when the feature flag and project setting are combined' do
      using RSpec::Parameterized::TableSyntax

      where(:flag_enabled, :setting_enabled, :message_template, :expected_issues) do
        true  | true  | "This doesn't close %s"      | []
        true  | false | "This doesn't close %s"      | [:issue]
        false | true  | "This doesn't close %s"      | [:issue]
        false | false | "This doesn't close %s"      | [:issue]
        true  | true  | "Closes %s"                  | [:issue]
        true  | false | "Closes %s"                  | [:issue]
        false | true  | "Closes %s"                  | [:issue]
        false | false | "Closes %s"                  | [:issue]
        true  | true  | "This does not\nclose %s"    | []
        true  | false | "This does not\nclose %s"    | [:issue]
        false | true  | "This does not\nclose %s"    | [:issue]
        true  | true  | "Not only fixes %s"          | [:issue]
        true  | true  | "It should not\n\nCloses %s" | [:issue]
      end

      with_them do
        before do
          stub_feature_flags(ignore_negated_issue_closing_keywords: flag_enabled)
          project.project_setting.update!(ignore_negated_closing_keywords: setting_enabled)
        end

        it 'closes the issue only when the flag and the setting both allow it' do
          message = format(message_template, reference)

          expect(subject.closed_by_message(message)).to eq(expected_issues.map { |name| public_send(name) })
        end
      end
    end

    context 'when projects differ' do
      it 'leaves the setting off for a project that has not turned it on' do
        expect(create(:project).project_setting.ignore_negated_closing_keywords?).to be(false)
      end

      it 'uses the setting on the project given to the extractor' do
        project.project_setting.update!(ignore_negated_closing_keywords: true)
        project2.project_setting.update!(ignore_negated_closing_keywords: false)

        on_project = described_class.new(project, project.creator)
        on_project2 = described_class.new(project2, project.creator)

        expect(on_project.closed_by_message("This doesn't close #{reference}")).to be_empty
        expect(on_project2.closed_by_message("This doesn't close #{issue2.to_reference}")).to eq([issue2])
      end

      it 'uses the feature flag actor of the project given to the extractor' do
        stub_feature_flags(ignore_negated_issue_closing_keywords: project)
        project.project_setting.update!(ignore_negated_closing_keywords: true)
        project2.project_setting.update!(ignore_negated_closing_keywords: true)

        on_project = described_class.new(project, project.creator)
        on_project2 = described_class.new(project2, project.creator)

        expect(on_project.closed_by_message("This doesn't close #{reference}")).to be_empty
        expect(on_project2.closed_by_message("This doesn't close #{issue2.to_reference}")).to eq([issue2])
      end
    end

    context 'with multiple references' do
      let_it_be(:other_issue) { create(:issue, project: project) }
      let_it_be(:third_issue) { create(:issue, project: project) }

      let(:reference2) { other_issue.to_reference }
      let(:reference3) { third_issue.to_reference }

      it 'fetches issues in single line message' do
        message = "Closes #{reference} and fix #{reference2}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue])
      end

      it 'fetches comma-separated issues references in single line message' do
        message = "Closes #{reference}, closes #{reference2}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue])
      end

      it 'fetches comma-separated issues numbers in single line message' do
        message = "Closes #{reference}, #{reference2} and #{reference3}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it 'allows oxford commas (comma before and) when referencing multiple issues' do
        message = "Closes #{reference}, #{reference2}, and #{reference3}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it 'allows spaces before commas when referencing multiple issues' do
        message = "Closes #{reference} , #{reference2} , and #{reference3}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it 'allows non-comma-separated issue numbers in single line message' do
        message = "Closes #{reference} #{reference2} #{reference3}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it 'allows mixed comma-separated and non-comma-separated issue numbers in single line message' do
        message = "Closes #{reference}, #{reference2} #{reference3}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it 'fetches issues in multi-line message' do
        message = "Awesome commit (closes #{reference})\nAlso fixes #{reference2}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue])
      end

      it 'fetches issues in hybrid message' do
        message = "Awesome commit (closes #{reference})\n"\
                  "Also fixing issues #{reference2}, #{reference3} and #4"

        expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue, third_issue])
      end

      it "fetches cross-project references" do
        message = "Closes #{reference} and #{cross_reference}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, issue2])
      end

      it "fetches cross-project URL references" do
        message = "Closes #{::Gitlab::UrlBuilder.instance.issue_url(issue2)}, #{reference} and #{::Gitlab::UrlBuilder.instance.issue_url(other_issue)}"

        expect(subject.closed_by_message(message))
            .to match_array([issue, issue2, other_issue])
      end

      it "ignores invalid cross-project URL references" do
        message = "Closes https://google.com#{::Gitlab::UrlBuilder.instance.issue_path(issue2)} and #{reference}"

        expect(subject.closed_by_message(message))
            .to match_array([issue])
      end

      context 'when there are more references than max allowed' do
        before do
          stub_const("Gitlab::ClosingIssueExtractor::MAX_CLOSING_ISSUES", 2)
        end

        it 'limits the returned references to the max allowed' do
          message = "Awesome commit (closes #{reference})\n"\
            "Also fixing issues #{reference2}, #{reference3} and #4"

          expect(subject.closed_by_message(message))
            .to match_array([issue, other_issue])
        end
      end
    end

    context "with autoclose referenced issues disabled" do
      before_all do
        project.update!(autoclose_referenced_issues: false)
      end

      it 'still includes issues from projects that have the setting disabled' do
        message = "Closes #{cross_reference} Closes #{reference}"
        expect(subject.closed_by_message(message)).to contain_exactly(issue, issue2)
      end
    end
  end

  def urls
    Gitlab::Routing.url_helpers
  end
end
