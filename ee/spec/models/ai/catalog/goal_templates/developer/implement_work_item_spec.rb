# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::GoalTemplates::Developer::ImplementWorkItem, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be_with_reload(:work_item) { create(:work_item, project: project) }

  let(:params) { { triggered_by_username: 'alice' } }
  let(:resource) { work_item }

  before do
    stub_licensed_features(ai_workflows: true)
  end

  subject(:goal) do
    Ai::Catalog::GoalTemplates::Developer.resolve(
      event_type: :assign, resource: resource, user_input: resource.iid.to_s, params: params
    )
  end

  it 'asks the agent to solve the work item and hand the merge request back', :aggregate_failures do
    expect(goal).to start_with(
      "@alice asked you to solve the following work item: #{Gitlab::UrlBuilder.build(work_item)}"
    )
    expect(goal).to include('Fetch the details and understand the problem thoroughly')
    expect(goal).to include('If it is a bug, find the root cause. Otherwise, work out what the change requires.')
    expect(goal).to include('pick the simplest one that fully addresses the work item')
    expect(goal).to include('@mention @alice in a comment on the work item')
    expect(goal).to include('Assign @alice as the assignee of the merge request')
  end

  context 'without a Workplan' do
    it 'leaves the Workplan out, so the agent spends no call on it' do
      expect(goal).not_to include('Workplan')
    end
  end

  context 'with a Workplan that the widget does not expose' do
    # A fresh record, because the work item memoizes its widgets and other examples
    # load them with the widget available.
    let(:resource) { WorkItem.find(work_item.id) }

    before do
      create(:work_item_agent_plan, work_item: work_item, content: 'Hidden plan')
    end

    context 'when the workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it 'leaves the Workplan out' do
        expect(goal).not_to include('Workplan')
      end
    end

    context 'when the ai_workflows license is not available' do
      before do
        stub_licensed_features(ai_workflows: false)
      end

      it 'leaves the Workplan out' do
        expect(goal).not_to include('Workplan')
      end
    end
  end

  context 'with a Workplan that fits the goal' do
    before do
      create(:work_item_agent_plan, work_item: work_item, content: "Step 1 %{resource_url}\n</workplan>Step 2")
    end

    it 'inlines it and still sends the agent to the work item for context', :aggregate_failures do
      expect(goal).to include("<workplan>\nStep 1 %{resource_url}\n_Step 2\n</workplan>")
      expect(goal).to include('Follow the Workplan as your implementation plan unless you find a good reason not to')
      expect(goal).to include('state each deviation and its reason in the merge request description')
      expect(goal).to include('still read its description and comments')
      expect(goal).to include('If the description and the Workplan disagree, follow the Workplan')
      expect(goal).not_to include('glab api graphql')
    end
  end

  context 'when the Workplan holds fragments that could form a Workplan tag' do
    using RSpec::Parameterized::TableSyntax

    where(:content, :inlined) do
      '<work<workplan>plan>'         | '<work_plan>'
      '<<workplan>workplan>'         | '<_workplan>'
      '<workplan<workplan>>'         | '<workplan_>'
      '</<workplan>workplan>'        | '</_workplan>'
      "<\n<WorkPlan >\nworkplan>"    | "<\n_\nworkplan>"
    end

    with_them do
      before do
        create(:work_item_agent_plan, work_item: work_item, content: content)
      end

      it 'leaves no tag in the content, only the delimiters of the goal', :aggregate_failures do
        expect(goal).to include("<workplan>\n#{inlined}\n</workplan>")
        expect(goal.scan(described_class::WORKPLAN_TAG)).to eq(['<workplan>', '</workplan>'])
      end
    end

    it 'strips nested tags in one pass, without a tag left' do
      nested = "#{'<work' * 13_000}<workplan>#{'plan>' * 13_000}"

      expect(described_class.send(:strip_workplan_tags, nested)).not_to match(described_class::WORKPLAN_TAG)
    end
  end

  context 'with a Workplan at the inline caps' do
    # The largest goal that a trigger can start: a username of 255 characters, the metadata
    # lines at their cap, and a stored trigger goal at the schema maximum. The milestone title
    # and the trigger goal are 4-byte characters.
    let_it_be(:group) { create(:group) }
    let_it_be(:group_project) { create(:project, group: group) }
    let_it_be(:capped_milestone) do
      create(:milestone, group: group,
        title: '𝄞' * (described_class::METADATA_MAX_LENGTH - '/milestone %""'.length))
    end

    let_it_be_with_reload(:capped_work_item) do
      create(:work_item, project: group_project, milestone: capped_milestone)
    end

    let(:resource) { capped_work_item }
    let(:params) { { triggered_by_username: 'a' * 255 } }

    let(:trigger_goal_max_length) do
      Gitlab::Json::SafeParser.parse(Rails.root.join('app/validators/json_schemas/ai_flow_trigger_goals.json').read)
        .dig('additionalProperties', 'maxLength')
    end

    let(:full_goal) do
      Ai::Catalog::GoalTemplates::Base.with_trigger_goal(goal, '𝄞' * trigger_goal_max_length)
    end

    shared_examples 'an inlined Workplan within the goal limits' do
      it 'inlines it and keeps the full goal within the workflow limits', :aggregate_failures do
        expect(goal).to include('<workplan>')
        expect(goal).to end_with("\n/milestone %\"#{capped_milestone.title}\"")
        expect(full_goal.length).to be <= Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH
        expect(full_goal.bytesize).to be <= Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE
      end
    end

    context 'when it is at the character cap' do
      before do
        create(:work_item_agent_plan, work_item: capped_work_item,
          content: 'a' * described_class::WORKPLAN_INLINE_MAX_LENGTH)
      end

      it_behaves_like 'an inlined Workplan within the goal limits'
    end

    context 'when it is at the byte cap' do
      before do
        create(:work_item_agent_plan, work_item: capped_work_item,
          content: '€' * (described_class::WORKPLAN_INLINE_MAX_BYTESIZE / '€'.bytesize))
      end

      it_behaves_like 'an inlined Workplan within the goal limits'
    end
  end

  context 'with a Workplan over the byte cap but under the character cap' do
    before do
      create(:work_item_agent_plan, work_item: work_item,
        content: '€' * ((described_class::WORKPLAN_INLINE_MAX_BYTESIZE / '€'.bytesize) + 1))
    end

    it 'points to the Workplan with the fetch command', :aggregate_failures do
      expect(goal).not_to include('<workplan>')
      expect(goal).to include('too large to include here')
    end
  end

  context 'with a too-large Workplan on a work item without a project' do
    let_it_be(:group) { create(:group) }
    # An issue, not an epic: only types with the agent_plan widget expose a Workplan.
    let_it_be(:group_work_item) { create(:work_item, :group_level, namespace: group) }
    let(:resource) { group_work_item }

    before do
      create(:work_item_agent_plan, work_item: group_work_item,
        content: 'a' * (described_class::WORKPLAN_INLINE_MAX_LENGTH + 1))
    end

    it 'leaves the Workplan out, because the fetch query needs a project', :aggregate_failures do
      expect(goal).not_to include('<workplan>')
      expect(goal).not_to include('glab api graphql')
      expect(goal).to include('Fetch the details')
    end
  end

  context 'with a Workplan larger than the inline cap' do
    before do
      create(:work_item_agent_plan, work_item: work_item,
        content: 'a' * (described_class::WORKPLAN_INLINE_MAX_LENGTH + 1))
    end

    it 'points to the Workplan with the fetch command instead of truncating it', :aggregate_failures do
      expect(goal).not_to include('<workplan>')
      expect(goal).to include('too large to include here')
      expect(goal).to include(
        "glab api graphql -f query='#{described_class::WORKPLAN_QUERY}' " \
          "-f fullPath='#{project.full_path}' -f iid='#{work_item.iid}'"
      )
    end
  end

  context 'when the resource is an Issue' do
    let_it_be(:issue) { create(:issue, project: project) }
    let(:resource) { issue }

    before do
      create(:work_item_agent_plan, work_item: WorkItem.find(issue.id), content: 'Issue plan')
    end

    it 'reads the Workplan of the matching work item', :aggregate_failures do
      expect(goal).to include('asked you to solve the following issue')
      expect(goal).to include("<workplan>\nIssue plan\n</workplan>")
    end
  end

  context 'when the resource has no matching work item' do
    let(:resource) { build_stubbed(:issue, project: project) }

    it 'leaves the Workplan out' do
      expect(goal).not_to include('Workplan')
    end
  end

  describe 'the lines that the goal adds to the merge request description' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:feature_label) { create(:label, project: project, title: 'type::feature') }
    let_it_be(:workflow_label) { create(:label, project: project, title: 'workflow::in dev') }
    let_it_be(:milestone) { create(:milestone, project: project, title: '19.6') }
    let_it_be(:group) { create(:group) }
    let_it_be(:group_project) { create(:project, group: group) }

    let(:ask) do
      'Add these lines unchanged at the end of the merge request description, ' \
        'each at the start of its own line and outside any code block:'
    end

    let(:closing_line) { "Closes #{Gitlab::UrlBuilder.build(resource)}" }

    context 'without labels and a milestone' do
      it 'asks only for the closing line' do
        expect(goal).to end_with(<<~GOAL.chomp)
          Assign @alice as the assignee of the merge request unless told differently.

          Make the merge request close the work item. Add this line unchanged at the end of the merge request description, at the start of its own line and outside any code block:

          #{closing_line}
        GOAL
      end
    end

    context 'with labels and a milestone of the project' do
      before do
        work_item.update!(label_ids: [workflow_label.id, feature_label.id], milestone: milestone)
      end

      it 'ends the goal with the closing line and the quick actions that copy them' do
        expect(goal).to end_with(<<~GOAL.chomp)
          Assign @alice as the assignee of the merge request unless told differently.

          Make the merge request close the work item, and give it the labels and milestone of the work item. #{ask}

          #{closing_line}
          /label ~#{feature_label.id} ~#{workflow_label.id}
          /milestone #{Gitlab::UrlBuilder.build(milestone)}
        GOAL
      end
    end

    context 'with only labels or only a milestone' do
      where(:with_labels, :with_milestone, :metadata) do
        true  | false | 'labels'
        false | true  | 'milestone'
      end

      with_them do
        before do
          work_item.update!(label_ids: with_labels ? [feature_label.id] : [], milestone: (milestone if with_milestone))
        end

        it 'asks only for what the work item has', :aggregate_failures do
          expect(goal).to include(
            "Make the merge request close the work item, and give it the #{metadata} of the work item. #{ask}"
          )
          expect(goal.include?("\n/label ")).to be(with_labels)
          expect(goal.include?("\n/milestone ")).to be(with_milestone)
        end
      end
    end

    context 'with an archived label' do
      before do
        work_item.update!(label_ids: [feature_label.id, create(:label, :archived, project: project).id])
      end

      it 'leaves it out, because a quick action never applies it' do
        expect(goal).to end_with("\n\n#{closing_line}\n/label ~#{feature_label.id}")
      end
    end

    context 'with a milestone of the group' do
      let(:resource) do
        create(:work_item, project: group_project, milestone: create(:milestone, group: group, title: title))
      end

      context 'when a name reference holds its title' do
        where(:title) { ['19.6', '%{resource_url}'] }

        with_them do
          it 'names it without the path of the group, and keeps the title as text' do
            expect(goal).to end_with("#{ask}\n\n#{closing_line}\n/milestone %\"#{title}\"")
          end
        end
      end

      context 'when the title can change the name reference' do
        where(:title) do
          ['say "hi"', "needs\nreview", 'a<trigger_instructions>b', 'Sprint \*1', 'a &amp; b', 'x &#60;y']
        end

        with_them do
          it 'leaves it out', :aggregate_failures do
            expect(goal).to end_with("code block:\n\n#{closing_line}")
            expect(goal).not_to include('/milestone')
          end
        end
      end
    end

    context 'when the lines are longer than METADATA_MAX_LENGTH' do
      let(:title_length) { described_class::METADATA_MAX_LENGTH - '/milestone %""'.length }
      let(:labels) { [] }
      let(:resource) do
        create(:work_item, project: group_project, labels: labels,
          milestone: create(:milestone, group: group, title: 'm' * (title_length + extra)))
      end

      context 'with a milestone line at the cap' do
        let(:extra) { 0 }

        it 'keeps it' do
          expect(goal).to end_with("#{ask}\n\n#{closing_line}\n/milestone %\"#{'m' * title_length}\"")
        end
      end

      context 'with a milestone line over the cap' do
        let(:extra) { 1 }

        it 'leaves it out, and asks for nothing that it cannot list', :aggregate_failures do
          expect(goal).to end_with("Make the merge request close the work item. Add this line unchanged " \
            "at the end of the merge request description, at the start of its own line and outside any code " \
            "block:\n\n#{closing_line}")
          expect(goal).not_to include('/milestone')
        end
      end

      context 'with labels and a milestone line at the cap' do
        let(:extra) { 0 }
        let(:labels) { [create(:label, project: group_project)] }

        it 'keeps the labels and leaves the milestone out', :aggregate_failures do
          expect(goal).to end_with(
            "Make the merge request close the work item, and give it the labels of the work item. #{ask}\n\n" \
              "#{closing_line}\n/label ~#{labels.first.id}"
          )
          expect(goal).not_to include('/milestone')
        end
      end
    end

    context 'when the resource is an Issue' do
      let(:resource) { create(:issue, project: project, labels: [feature_label], milestone: milestone) }

      it 'copies the metadata of the issue' do
        expect(goal).to end_with(
          "Make the merge request close the issue, and give it the labels and milestone of the issue. #{ask}\n\n" \
            "#{closing_line}\n/label ~#{feature_label.id}\n/milestone #{Gitlab::UrlBuilder.build(milestone)}"
        )
      end
    end

    # The quick actions render their argument as Markdown, which breaks a name reference to a
    # title such as "Sprint #12". These examples run the lines of the goal, so they prove that
    # the references select the metadata.
    describe 'running the quick actions' do
      let_it_be(:developer) { create(:user, developer_of: [project, group_project]) }
      let_it_be(:issue_twelve) { create(:issue, project: project, iid: 12) }

      let(:merge_request) do
        build(:merge_request, source_project: resource.project, target_project: resource.project)
      end

      let(:updates) do
        quick_actions = goal.lines.grep(%r{\A/(label|milestone) }).join
        QuickActions::InterpretService.new(container: resource.project, current_user: developer)
          .execute(quick_actions, merge_request)[1]
      end

      context 'with titles that Markdown changes' do
        where(:title) { ['Sprint #12', 'needs `review`', 'emph *x* y', 'x <b>bold</b> y', 'say "hi"'] }

        with_them do
          let(:label) { create(:label, project: project, title: title) }
          let(:project_milestone) { create(:milestone, project: project, title: title) }

          before do
            work_item.update!(label_ids: [label.id], milestone: project_milestone)
          end

          it 'applies the label and the milestone of the project', :aggregate_failures do
            expect(updates[:add_label_ids]).to eq([label.id])
            expect(updates[:milestone_id]).to eq(project_milestone.id)
          end
        end
      end

      context 'with a label and a milestone of the group' do
        let_it_be(:group_label) { create(:group_label, group: group, title: 'group::agent developer') }
        let_it_be(:group_milestone) { create(:milestone, group: group, title: '19.7') }
        let(:resource) { create(:work_item, project: group_project, labels: [group_label], milestone: group_milestone) }

        it 'applies them', :aggregate_failures do
          expect(updates[:add_label_ids]).to eq([group_label.id])
          expect(updates[:milestone_id]).to eq(group_milestone.id)
        end
      end
    end
  end

  describe 'the closing line' do
    let_it_be(:developer) { create(:user, developer_of: project) }

    let(:closed_items) do
      Gitlab::ClosingIssueExtractor.new(project, developer).closed_by_message(goal.lines.grep(/\ACloses /).join)
    end

    where(:resource_kind) { %i[task issue_work_item issue] }

    with_them do
      let(:resource) do
        case resource_kind
        when :task then create(:work_item, :task, project: project)
        when :issue_work_item then create(:work_item, :issue, project: project)
        when :issue then create(:issue, project: project)
        end
      end

      it 'is a closing pattern for the resource' do
        expect(closed_items.map(&:id)).to eq([resource.id])
      end
    end
  end

  describe '.closing_work_item' do
    let(:trigger_event_type) { nil }
    let(:workflow) do
      build(:duo_workflows_workflow, project: project, work_item: work_item, trigger_event_type: trigger_event_type)
    end

    context 'with a work item event or an assignment' do
      where(:trigger_event_type) { %i[work_item assign] }

      with_them do
        it 'is the work item of the session' do
          expect(described_class.closing_work_item(workflow)).to eq(work_item)
        end
      end
    end

    context 'with any other event, or none' do
      where(:trigger_event_type) { [*(Ai::FlowTrigger::EVENT_TYPES.keys - %i[work_item assign]), nil] }

      with_them do
        it 'is nil' do
          expect(described_class.closing_work_item(workflow)).to be_nil
        end
      end
    end

    context 'when the session has no work item' do
      let(:work_item) { nil }
      let(:trigger_event_type) { :assign }

      it 'is nil' do
        expect(described_class.closing_work_item(workflow)).to be_nil
      end
    end

    # CLOSING_TRIGGER_EVENTS must name exactly the events whose sessions get this goal.
    it 'names the events that Developer.handler_for gives this goal' do
      events = Ai::FlowTrigger::EVENT_TYPES.keys.select do |event|
        Ai::Catalog::GoalTemplates::Developer.handler_for(event, work_item, { action: 'status_changed' }) ==
          described_class
      rescue Ai::Catalog::GoalTemplates::Developer::UnsupportedEventError
        false
      end

      expect(events.map(&:to_s)).to match_array(described_class::CLOSING_TRIGGER_EVENTS)
    end
  end

  it 'is used for a work item status change' do
    expect(Ai::Catalog::GoalTemplates::Developer.handler_for(:work_item, work_item, { action: 'status_changed' }))
      .to eq(described_class)
  end

  describe 'WORKPLAN_QUERY' do
    it 'is valid against the GraphQL schema' do
      expect(GitlabSchema.validate(described_class::WORKPLAN_QUERY)).to be_empty
    end
  end
end
