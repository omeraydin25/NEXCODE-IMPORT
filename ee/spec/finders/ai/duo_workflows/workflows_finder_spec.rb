# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::WorkflowsFinder, feature_category: :duo_agent_platform do
  let_it_be_with_reload(:ai_settings) { create(:namespace_ai_settings, duo_workflow_mcp_enabled: true) }
  let_it_be_with_reload(:group) { create(:group, ai_settings: ai_settings) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:user) { create(:user, developer_of: group) }

  before do
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
  end

  describe '#default_options' do
    subject(:default_options) { described_class.new(current_user: user).default_options }

    it 'returns the default options' do
      expect(default_options).to eq({ sort: 'created_desc' })
    end
  end

  describe '#resolve_type' do
    let_it_be(:workflows) do
      %w[chat some_cool_agent another_cool_agent].map do |workflow_definition|
        create(:duo_workflows_workflow, :created, project: project, user: user, created_at: 2.days.ago,
          workflow_definition: workflow_definition)
      end
    end

    let(:type) { 'chat' }

    let(:options) { { current_user: user, source: user, type: type } }

    before do
      allow(::Ai::FoundationalChatAgent).to receive(:workflow_definitions).and_return(%w[chat some_cool_agent])
    end

    subject(:results) { described_class.new(options).results }

    context 'when is foundational_chat_agents' do
      let(:type) { 'foundational_chat_agents' }

      it 'fetches workflows for foundational chat agents' do
        expect(results).to match_array([workflows[0], workflows[1]])
      end
    end

    context 'when is non_foundational_chat_agents' do
      let(:type) { 'non_foundational_chat_agents' }

      it 'fetches workflows that are not foundational chat agents' do
        expect(results).to match_array([workflows[2]])
      end
    end

    context 'when is chat' do
      it 'fetches only workflows for duo agent chat' do
        expect(results).to match_array([workflows[0]])
      end
    end

    context 'when type is not a string' do
      let(:type) { 123 }

      it 'raises an ArgumentError' do
        expect { results }.to raise_error(ArgumentError, /type must be a string/)
      end
    end
  end

  describe '#resolve_sort' do
    subject(:results) { described_class.new(options).results }

    let(:options) { { current_user: user, source: user, sort: sort } }

    context 'when sorting is created' do
      let_it_be(:first_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, created_at: 2.days.ago)
      end

      let_it_be(:second_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, created_at: 1.day.ago)
      end

      context 'and direction is asc' do
        let(:sort) { 'created_asc' }

        it 'orders results by created_at ascending' do
          expect(results).to eq([first_workflow, second_workflow])
        end
      end

      context 'and direction is desc' do
        let(:sort) { 'created_desc' }

        it 'orders results by created_at descending' do
          expect(results.records).to eq([second_workflow, first_workflow])
        end
      end

      context 'and direction is invalid' do
        let(:sort) { 'created' }

        it 'falls back to ascending direction' do
          expect(results).to eq([first_workflow, second_workflow])
        end
      end
    end

    context 'when timestamps are equal' do
      let_it_be(:created_at) { 1.day.ago }
      let_it_be(:older_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, created_at: created_at)
      end

      let_it_be(:newer_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, created_at: created_at)
      end

      let(:sort) { 'created_desc' }

      it 'orders results by id in the same direction' do
        expect(results.records).to eq([newer_workflow, older_workflow])
      end
    end

    context 'when sorting is status' do
      let_it_be(:created_workflow) do
        create(:duo_workflows_workflow, :created, project: project, user: user, created_at: 2.days.ago)
      end

      let_it_be(:running_workflow) do
        create(:duo_workflows_workflow, :running, project: project, user: user, created_at: 1.day.ago)
      end

      context 'and direction is asc' do
        let(:sort) { 'status_asc' }

        it 'orders results by their status ascending' do
          expect(results).to eq([created_workflow, running_workflow])
        end
      end

      context 'and direction is desc' do
        let(:sort) { 'status_desc' }

        it 'orders results by their status descending' do
          expect(results.records).to eq([running_workflow, created_workflow])
        end
      end
    end
  end

  describe '.search_terms' do
    using RSpec::Parameterized::TableSyntax

    where(:term, :expected) do
      'soft devel'                | %w[soft devel]
      'soft devel 123 #456'       | %w[soft devel]
      '"soft devel" fix'          | ['"soft devel"', 'fix']
      'fix "soft devel"'          | ['fix', '"soft devel"']
      'a01 a02 a03 a04 a05 a06 a07 a08 a09 a10 a11' | %w[a01 a02 a03 a04 a05 a06 a07 a08 a09 a10]
    end

    with_them do
      it 'removes IDs, keeps quoted phrases and caps the terms in typed order' do
        expect(described_class.search_terms(term)).to eq(expected)
      end
    end
  end

  describe '.search_term_count' do
    using RSpec::Parameterized::TableSyntax

    where(:term, :expected) do
      'ab cd efgh'      | 1
      'ab cd'           | 1
      '123 #456'        | 0
      'soft devel 123'  | 2
    end

    with_them do
      it 'counts the terms the search matches on' do
        expect(described_class.search_term_count(term)).to eq(expected)
      end
    end

    context 'with more than MAX_SEARCH_WORDS words' do
      let(:term) { Array.new(Ai::DuoWorkflows::WorkflowsFinder::MAX_SEARCH_WORDS + 1) { |i| "w#{i}0" }.join(' ') }

      it 'counts only the capped terms' do
        expect(described_class.search_term_count(term))
          .to eq(Ai::DuoWorkflows::WorkflowsFinder::MAX_SEARCH_WORDS)
      end
    end
  end

  describe '#resolve_search' do
    using RSpec::Parameterized::TableSyntax

    subject(:query) { described_class.new(options).results.to_sql }

    let(:options) do
      { current_user: user, source: user, search: term }
    end

    context 'when the caller opts in with guard_search' do
      subject(:query) { described_class.new(options.merge(guard_search: true)).results.to_sql }

      # rubocop:disable Layout/LineLength -- Required for formatting of table
      where(:term, :filter_by_words, :filter_by_ids) do
        '123'                                                | []                                                     | [123]
        '#456'                                               | []                                                     | [456]
        'soft devel'                                         | %w[soft devel]                                         | []
        # Short tokens like 'v1' are dropped by the 3-char minimum
        'soft devel v1'                                      | %w[soft devel]                                         | []
        'soft devel 123'                                     | %w[soft devel]                                         | [123]
        'soft devel #123'                                    | %w[soft devel]                                         | [123]
        '#123 soft devel'                                    | %w[soft devel]                                         | [123]
        'soft devel v1 #123'                                 | %w[soft devel]                                         | [123]
        'soft devel v1 123 456'                              | %w[soft devel]                                         | [123, 456]
        'soft devel v1 #123 #456'                            | %w[soft devel]                                         | [123, 456]
        'soft devel v13 #123 456'                            | %w[soft devel v13]                                     | [123, 456]
        'http://example.com/group/proj/-/pipelines/1154'     | %w[http://example.com/group/proj/-/pipelines/1154]     | []
        'fix http://example.com/group/proj/-/pipelines/1154' | %w[fix http://example.com/group/proj/-/pipelines/1154] | []
        '#42 http://example.com/group/proj/-/pipelines/1154' | %w[http://example.com/group/proj/-/pipelines/1154]     | [42]
      end
      # rubocop:enable Layout/LineLength

      with_them do
        it 'fuzzy searches words that meet the 3-char minimum' do
          if filter_by_words.empty?
            expect(query).not_to include('ILIKE')
          else
            expected_query = [:workflow_definition, :goal].map do |column|
              filter_by_words.map do |word|
                Ai::DuoWorkflows::Workflow.arel_table[column].matches("%#{word}%")
              end.reduce(:and)
            end.reduce(:or).to_sql

            expect(query).to include(expected_query)
          end
        end

        it 'filters by IDs' do
          if filter_by_ids.empty?
            expect(query).not_to match(/"duo_workflows_workflows"\."id" (=|IN) /)
          elsif filter_by_ids.many?
            expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:id].in(filter_by_ids).to_sql)
          else
            expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:id].eq(filter_by_ids.first).to_sql)
          end
        end
      end

      context 'with more than MAX_SEARCH_WORDS words' do
        let(:options) { { current_user: user, source: user, search: 'aaa bbb ccc ddd eee fff ggg hhh iii jjj kkk' } }

        it 'caps the search at MAX_SEARCH_WORDS words' do
          # Only the first 10 words should appear as ILIKE patterns
          # MAX_SEARCH_WORDS words x 2 columns (workflow_definition, goal)
          expect(query.scan('ILIKE').count).to eq(Ai::DuoWorkflows::WorkflowsFinder::MAX_SEARCH_WORDS * 2)
        end
      end

      context 'with more than MAX_SEARCH_WORDS words separated by non-breaking spaces' do
        let(:options) do
          { current_user: user, source: user, search: %w[aaa bbb ccc ddd eee fff ggg hhh iii jjj kkk].join("\u00a0") }
        end

        it 'still caps the search at MAX_SEARCH_WORDS words' do
          expect(query.scan('ILIKE').count).to eq(Ai::DuoWorkflows::WorkflowsFinder::MAX_SEARCH_WORDS * 2)
        end
      end

      context 'with short words before MAX_SEARCH_WORDS matchable words' do
        let(:options) { { current_user: user, source: user, search: 'v1 v2 v3 aaa bbb ccc ddd eee fff ggg hhh' } }

        it 'does not let short words use up the cap', :aggregate_failures do
          expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:goal].matches('%hhh%').to_sql)
          expect(query.scan('ILIKE').count).to eq(8 * 2)
        end
      end

      context 'with more than MAX_SEARCH_WORDS unbalanced quoted words' do
        let(:options) do
          { current_user: user, source: user, search: Array.new(11) { |i| "\"#{(97 + i).chr * 2}" }.join(' ') }
        end

        it 'still caps the search at MAX_SEARCH_WORDS words' do
          expect(query.scan('ILIKE').count).to eq(Ai::DuoWorkflows::WorkflowsFinder::MAX_SEARCH_WORDS * 2)
        end
      end

      context 'when every word is shorter than 3 characters' do
        let(:options) { { current_user: user, source: user, search: 'v1' } }

        it 'matches the whole term exactly in each column' do
          expected_query = [:workflow_definition, :goal].map do |column|
            Ai::DuoWorkflows::Workflow.arel_table[column].matches('v1')
          end.reduce(:or).to_sql

          expect(query).to include(expected_query)
        end
      end

      context 'with a quoted phrase' do
        let(:options) { { current_user: user, source: user, search: 'aaa "bbb ccc" ddd' } }

        it 'keeps the phrase as one search term' do
          expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:goal].matches('%bbb ccc%').to_sql)
        end
      end

      context 'with a quoted phrase typed before more than MAX_SEARCH_WORDS other words' do
        let(:options) do
          { current_user: user, source: user, search: '"bbb ccc" w01 w02 w03 w04 w05 w06 w07 w08 w09 w10' }
        end

        it 'keeps the phrase and drops the trailing words', :aggregate_failures do
          expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:goal].matches('%bbb ccc%').to_sql)
          expect(query).not_to include('w10')
        end
      end

      context 'when the query is project-scoped' do
        let(:options) { { current_user: user, source: project, search: 'something' } }

        it 'restricts the scan to the recency window' do
          expect(query).to match(/created_at"? > /)
        end
      end

      context 'with matching sessions inside and outside the recency window' do
        subject(:results) { described_class.new(options.merge(guard_search: true)).results }

        let_it_be(:recent_session) do
          create(:duo_workflows_workflow, project: project, user: user, environment: :web,
            goal: 'fix the window', created_at: 10.days.ago)
        end

        let_it_be(:old_session) do
          create(:duo_workflows_workflow, project: project, user: user, environment: :web,
            goal: 'fix the window', created_at: 40.days.ago)
        end

        where(:scope_options) do
          [
            [{ source: :project }],
            [{ source: :user, project_id: :project_id }],
            [{ source: :user, project_path: :project_path }]
          ]
        end

        with_them do
          let(:options) do
            values = { project: project, user: user, project_id: project.id, project_path: project.full_path }

            { current_user: user, search: 'window' }.merge(scope_options.transform_values { |key| values[key] })
          end

          it 'returns only the session created inside the window' do
            expect(results).to contain_exactly(recent_session)
          end
        end

        context 'when the query is user-scoped' do
          let(:options) { { current_user: user, source: user, search: 'window' } }

          it 'returns only the session created inside the window' do
            expect(results).to contain_exactly(recent_session)
          end
        end
      end

      context 'when the query is user-scoped (not project-scoped)' do
        let(:options) { { current_user: user, source: user, search: 'something' } }

        it 'restricts the scan to the recency window' do
          expect(query).to match(/created_at"? > /)
        end
      end

      context 'when the caller does not opt in with guard_search' do
        subject(:query) { described_class.new(options).results.to_sql }

        let(:options) { { current_user: user, source: project, search: 'soft v1' } }

        it 'uses the unguarded search without the recency window', :aggregate_failures do
          expect(query).to include(Ai::DuoWorkflows::Workflow.arel_table[:goal].matches('%v1%').to_sql)
          expect(query).not_to match(/created_at"? > /)
        end
      end
    end
  end

  describe '#resolve_updated_after' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:old_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, updated_at: 40.days.ago)
    end

    let_it_be(:recent_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, updated_at: 10.days.ago)
    end

    let_it_be(:very_recent_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, updated_at: 1.day.ago)
    end

    context 'when updated_after is provided' do
      let(:options) do
        { current_user: user, source: user, updated_after: 30.days.ago }
      end

      it 'returns only workflows updated after the specified date' do
        expect(results).to match_array([recent_workflow, very_recent_workflow])
      end

      it 'excludes workflows updated before the specified date' do
        expect(results).not_to include(old_workflow)
      end
    end

    context 'when updated_after is not provided' do
      let(:options) do
        { current_user: user, source: user }
      end

      it 'returns all workflows' do
        expect(results).to match_array([old_workflow, recent_workflow, very_recent_workflow])
      end
    end
  end

  describe 'created_after and created_before' do
    let_it_be(:old_workflow) { create(:duo_workflows_workflow, project: project, user: user, created_at: 3.days.ago) }
    let_it_be(:middle_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, created_at: 2.days.ago)
    end

    let_it_be(:new_workflow) { create(:duo_workflows_workflow, project: project, user: user, created_at: 1.day.ago) }

    it 'returns only workflows created inside the range' do
      results = described_class.new(
        current_user: user, source: user, created_after: 52.hours.ago, created_before: 44.hours.ago
      ).results

      expect(results).to contain_exactly(middle_workflow)
    end
  end

  describe '#resolve_flow_triggers' do
    let_it_be(:flow_trigger) { create(:ai_flow_trigger, project: project) }
    let_it_be(:trigger_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, trigger_flow_trigger: flow_trigger,
        service_account: flow_trigger.user)
    end

    before_all do
      create(:duo_workflows_workflow, project: project, user: user, trigger_flow_trigger: flow_trigger,
        service_account: create(:service_account))
      create(:duo_workflows_workflow, project: project, user: user)
    end

    it 'returns the sessions of the flow trigger under its service account' do
      results = described_class.new(current_user: user, source: user, flow_triggers: [flow_trigger]).results

      expect(results).to contain_exactly(trigger_workflow)
    end
  end

  describe 'filtering by ids option' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:workflow_a) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:workflow_b) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:workflow_c) { create(:duo_workflows_workflow, project: project, user: user) }

    context 'when ids is a populated array' do
      let(:options) do
        { current_user: user, source: user, ids: [workflow_a.id, workflow_c.id] }
      end

      it 'returns only the matching workflows' do
        expect(results).to match_array([workflow_a, workflow_c])
      end
    end

    context 'when ids contains an id the user does not own' do
      let_it_be(:other_user) { create(:user) }
      let_it_be(:other_workflow) { create(:duo_workflows_workflow, project: project, user: other_user) }

      let(:options) do
        { current_user: user, source: user, ids: [workflow_a.id, other_workflow.id] }
      end

      it 'filters out unauthorized workflows via the base_query scope' do
        expect(results).to match_array([workflow_a])
      end
    end

    context 'when ids is an empty array' do
      let(:options) do
        { current_user: user, source: user, ids: [] }
      end

      it 'returns no workflows because id_in([]) matches nothing' do
        expect(results).to be_empty
      end
    end

    context 'when ids is not provided' do
      let(:options) do
        { current_user: user, source: user }
      end

      it 'returns all workflows for the user' do
        expect(results).to match_array([workflow_a, workflow_b, workflow_c])
      end
    end
  end

  describe '#resolve_project_id' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:other_project) { create(:project, :public, group: group) }
    let_it_be(:workflow_in_project) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:workflow_in_other_project) { create(:duo_workflows_workflow, project: other_project, user: user) }

    let(:options) { { current_user: user, source: user, project_id: project_id } }

    context 'when the user can access the project' do
      let(:project_id) { project.id }

      it 'returns only the workflows for that project' do
        expect(results).to match_array([workflow_in_project])
      end
    end

    context 'when the user cannot access the project' do
      let(:project_id) { other_project.id }

      before do
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, other_project).and_return(false)
      end

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when the project does not exist' do
      let(:project_id) { non_existing_record_id }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when source is a Project instance' do
      let_it_be(:pipeline_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, environment: :web)
      end

      let(:options) { { current_user: user, source: project, project_id: other_project.id } }

      it 'returns the query without filtering by project_id' do
        expect(results).to match_array([pipeline_workflow])
      end
    end
  end

  describe 'base query' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:own_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:private_project) { create(:project, :private) }
    let_it_be(:private_project_workflow) do
      create(:duo_workflows_workflow, project: private_project, user: user, environment: :web)
    end

    context 'when current_user is nil' do
      let(:options) { { current_user: nil, source: user } }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when source is a project the user cannot use Duo workflows in' do
      let(:options) { { current_user: user, source: private_project } }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when the user can only read vulnerability flow sessions in the project' do
      let_it_be(:security_manager) { create(:user, security_manager_of: private_project) }
      let_it_be(:vulnerability_workflow) do
        create(:duo_workflows_workflow, project: private_project, environment: :ambient,
          workflow_definition: 'business_context_security_guidelines/experimental')
      end

      let(:options) { { current_user: security_manager, source: private_project } }

      before do
        stub_licensed_features(security_dashboard: true)
        allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(private_project).and_return(true)
        private_project.project_setting.update!(duo_features_enabled: true)
      end

      it 'returns only the vulnerability flow sessions' do
        expect(results).to contain_exactly(vulnerability_workflow)
      end

      it 'does not return vulnerability flow sessions created more than 7 days ago' do
        old_vulnerability_workflow = create(:duo_workflows_workflow, project: private_project, environment: :ambient,
          workflow_definition: 'business_context_security_guidelines/experimental', created_at: 8.days.ago)

        expect(results).not_to include(old_vulnerability_workflow)
      end

      context 'when read_vulnerability_duo_workflow_sessions is disabled' do
        before do
          stub_feature_flags(read_vulnerability_duo_workflow_sessions: false)
        end

        it 'returns no workflows' do
          expect(results).to be_empty
        end
      end

      context 'when Duo Agent Platform is off for the project' do
        before do
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(private_project).and_return(false)
        end

        it 'returns no workflows' do
          expect(results).to be_empty
        end
      end
    end

    context 'when both project_path and project_id are given' do
      let(:options) { { current_user: user, source: user, project_path: project.full_path, project_id: project.id } }

      it 'raises instead of picking one' do
        expect { results }.to raise_error(ArgumentError, 'project_path and project_id cannot be used together')
      end
    end

    context 'when the project_path option is given' do
      let(:options) { { current_user: user, source: user, project_path: project_path } }

      context 'when the user can use Duo workflows in the project' do
        let(:project_path) { project.full_path }

        it 'returns the user workflows for that project' do
          expect(results).to contain_exactly(own_workflow)
        end
      end

      context 'when the user cannot use Duo workflows in the project' do
        let(:project_path) { private_project.full_path }

        it 'returns no workflows' do
          expect(results).to be_empty
        end
      end
    end
  end

  describe '#resolve_work_item_iid' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:other_project) { create(:project, :public, group: group) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:linked_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:unlinked_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

    # In `project`, but linked to a work item in `other_project` that shares `work_item`'s IID,
    # so only the project scoping of the work item lookup excludes it.
    let_it_be(:other_project_work_item_workflow) do
      create(:duo_workflows_workflow, project: project, user: user).tap do |workflow|
        other_work_item = create(:work_item, project: other_project, iid: work_item.iid)
        create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: other_work_item)
      end
    end

    let(:options) { { current_user: user, source: user, project_id: project.id, work_item_iid: work_item.iid.to_s } }

    before_all do
      create(:duo_workflows_workflow_work_item, workflow: linked_workflow, work_item: work_item)
    end

    it 'returns only the workflows linked to the work item in that project' do
      expect(results).to contain_exactly(linked_workflow)
    end

    context 'when a workflow sets the work item without a link row' do
      let_it_be(:column_only_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, issue: work_item)
      end

      it 'returns it with the linked workflows' do
        expect(results).to contain_exactly(linked_workflow, column_only_workflow)
      end
    end

    context 'when the source is the project' do
      let_it_be(:project_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, environment: :web).tap do |workflow|
          create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: work_item)
        end
      end

      let(:options) { { current_user: user, source: project, work_item_iid: work_item.iid.to_s } }

      it 'uses the source project without a project_id' do
        expect(results).to contain_exactly(project_workflow)
      end

      context 'when project_id names a different project' do
        let(:options) do
          { current_user: user, source: project, project_id: other_project.id, work_item_iid: work_item.iid.to_s }
        end

        it 'still looks up the work item in the source project' do
          expect(results).to contain_exactly(project_workflow)
        end
      end
    end

    context 'when the iid has no work item in the project' do
      let(:options) do
        { current_user: user, source: user, project_id: project.id, work_item_iid: non_existing_record_iid.to_s }
      end

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'without a project_id' do
      let(:options) { { current_user: user, source: user, work_item_iid: work_item.iid.to_s } }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when project_path is provided instead of project_id' do
      let_it_be(:path_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, issue: work_item)
      end

      let(:options) do
        { current_user: user, source: user, project_path: project.full_path,
          work_item_iid: work_item.iid.to_s }
      end

      it 'resolves the project from the path and returns matching workflows' do
        expect(results).to contain_exactly(linked_workflow, path_workflow)
      end

      context 'when the project_path does not match any project' do
        let(:options) do
          { current_user: user, source: user, project_path: 'nonexistent/project',
            work_item_iid: work_item.iid.to_s }
        end

        it 'returns no workflows' do
          expect(results).to be_empty
        end
      end
    end
  end

  describe '#resolve_merge_request_iid' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:other_project) { create(:project, :public, group: group) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }
    let_it_be(:linked_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
    let_it_be(:unlinked_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

    # In `project`, but linked to a merge request in `other_project` that shares `merge_request`'s IID,
    # so only the project scoping of the merge request lookup excludes it.
    let_it_be(:other_project_merge_request_workflow) do
      create(:duo_workflows_workflow, project: project, user: user).tap do |workflow|
        other_merge_request = create(:merge_request, source_project: other_project, iid: merge_request.iid)
        create(:duo_workflows_workflow_merge_request, workflow: workflow, merge_request: other_merge_request)
      end
    end

    let(:options) do
      { current_user: user, source: user, project_id: project.id, merge_request_iid: merge_request.iid.to_s }
    end

    before_all do
      create(:duo_workflows_workflow_merge_request, workflow: linked_workflow, merge_request: merge_request)
    end

    it 'returns only the workflows linked to the merge request in that project' do
      expect(results).to contain_exactly(linked_workflow)
    end

    context 'when a workflow sets the merge request without a link row' do
      let_it_be(:column_only_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, merge_request: merge_request)
      end

      it 'returns it with the linked workflows' do
        expect(results).to contain_exactly(linked_workflow, column_only_workflow)
      end
    end

    context 'when the source is the project' do
      let_it_be(:project_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, environment: :web, merge_request: merge_request)
      end

      let(:options) { { current_user: user, source: project, merge_request_iid: merge_request.iid.to_s } }

      it 'uses the source project without a project_id' do
        expect(results).to contain_exactly(project_workflow)
      end

      context 'when project_id names a different project' do
        let(:options) do
          { current_user: user, source: project, project_id: other_project.id,
            merge_request_iid: merge_request.iid.to_s }
        end

        it 'uses the source project, not the project_id argument' do
          expect(results).to contain_exactly(project_workflow)
        end
      end
    end

    context 'when the iid has no merge request in the project' do
      let(:options) do
        { current_user: user, source: user, project_id: project.id, merge_request_iid: non_existing_record_iid.to_s }
      end

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'without a project_id' do
      let(:options) { { current_user: user, source: user, merge_request_iid: merge_request.iid.to_s } }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end

    context 'when project_path is provided instead of project_id' do
      let_it_be(:path_workflow) do
        create(:duo_workflows_workflow, project: project, user: user, merge_request: merge_request)
      end

      let(:options) do
        { current_user: user, source: user, project_path: project.full_path, merge_request_iid: merge_request.iid.to_s }
      end

      it 'resolves the project from the path and returns matching workflows' do
        expect(results).to contain_exactly(linked_workflow, path_workflow)
      end

      context 'when the project_path does not match any project' do
        let(:options) do
          { current_user: user, source: user, project_path: 'nonexistent/project',
            merge_request_iid: merge_request.iid.to_s }
        end

        it 'returns no workflows' do
          expect(results).to be_empty
        end
      end
    end
  end

  describe 'project source listing and private messaging sessions' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:other_user) { create(:user, developer_of: group) }

    let_it_be(:own_pipeline_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, environment: :web)
    end

    let_it_be(:foreign_pipeline_workflow) do
      create(:duo_workflows_workflow, project: project, user: other_user, environment: :web)
    end

    let_it_be(:own_slack_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, environment: :web,
        messaging_callback_context: { 'adapter' => 'slack' })
    end

    let_it_be(:foreign_slack_workflow) do
      create(:duo_workflows_workflow, project: project, user: other_user, environment: :web,
        messaging_callback_context: { 'adapter' => 'slack' })
    end

    let_it_be(:foreign_note_mention_workflow) do
      create(:duo_workflows_workflow, project: project, user: other_user, environment: :web,
        messaging_callback_context: { 'adapter' => 'gitlab_duo_note', 'note_id' => 1 })
    end

    let(:options) { { current_user: user, source: project } }

    it 'excludes only other users private messaging sessions' do
      expect(results).to match_array([
        own_pipeline_workflow, foreign_pipeline_workflow, own_slack_workflow, foreign_note_mention_workflow
      ])
    end
  end

  describe '#resolve_statuses' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:input_required_workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: user)
    end

    let_it_be(:plan_approval_workflow) do
      create(:duo_workflows_workflow, :plan_approval_required, project: project, user: user)
    end

    let_it_be(:tool_call_approval_workflow) do
      create(:duo_workflows_workflow, :tool_call_approval_required, project: project, user: user)
    end

    context 'when filtering by a subset of the awaiting_input statuses' do
      let(:options) do
        {
          current_user: user,
          source: user,
          statuses: [plan_approval_workflow.status, tool_call_approval_workflow.status]
        }
      end

      it 'excludes the other statuses in the same group' do
        expect(results).to match_array([plan_approval_workflow, tool_call_approval_workflow])
      end
    end

    context 'when statuses is an empty array' do
      let(:options) { { current_user: user, source: user, statuses: [] } }

      it 'returns no workflows' do
        expect(results).to be_empty
      end
    end
  end

  describe '#results' do
    subject(:results) { described_class.new(options).results }

    let(:options) { { current_user: user, source: user } }

    let_it_be(:empty_cli_session) do
      create(:duo_workflows_workflow, :duo_cli, :created, project: project, user: user)
    end

    let_it_be(:empty_acp_session) do
      create(:duo_workflows_workflow, :created, project: project, user: user, source_type: :duo_cli_acp)
    end

    before_all do
      create(:duo_workflows_workflow, :duo_cli, :created, project: project, user: create(:user))
    end

    it 'does not apply the list-only CLI filter to the shared finder' do
      expect(results).to contain_exactly(empty_cli_session, empty_acp_session)
    end
  end

  describe '#resolve_exclude_source_types' do
    subject(:results) { described_class.new(options).results }

    let_it_be(:cli_workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: user,
        source_type: :duo_cli_interactive)
    end

    let_it_be(:slack_workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: user, source_type: :slack)
    end

    let_it_be(:legacy_workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: user, source_type: nil)
    end

    let_it_be(:running_legacy_workflow) do
      create(:duo_workflows_workflow, :running, project: project, user: user, source_type: nil)
    end

    context 'when excluding duo_cli_interactive' do
      let(:options) { { current_user: user, source: user, exclude_source_types: %w[duo_cli_interactive] } }

      it 'keeps workflows from other sources and those without a source type' do
        expect(results).to contain_exactly(slack_workflow, legacy_workflow, running_legacy_workflow)
      end
    end

    context 'when composed with statuses' do
      let(:options) do
        {
          current_user: user,
          source: user,
          statuses: [legacy_workflow.status],
          exclude_source_types: %w[duo_cli_interactive]
        }
      end

      it 'applies both filters' do
        expect(results).to contain_exactly(slack_workflow, legacy_workflow)
      end
    end

    context 'when exclude_source_types is not provided' do
      let(:options) { { current_user: user, source: user } }

      it 'does not filter by source type' do
        expect(results).to include(cli_workflow, slack_workflow, legacy_workflow, running_legacy_workflow)
      end
    end
  end
end
