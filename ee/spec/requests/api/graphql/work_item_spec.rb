# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.work_item(id)', feature_category: :team_planning do
  incident_url = 'https://gitlab.com/gitlab-org/quality/engineering-productivity/master-broken-incidents/-/issues/15782'

  include_context 'with work item request context EE'

  let(:current_user) { guest }

  let_it_be(:iteration) do
    create(:iteration, iterations_cadence: create(:iterations_cadence, group: project.group)).tap do |iteration|
      work_item.update!(iteration: iteration)
    end
  end

  let_it_be_with_reload(:group_work_item) do
    create(:work_item, :group_level, namespace: group, author: developer)
  end

  let_it_be_with_reload(:shared_pats) do
    [developer, guest].to_h { |user| [user.id, create(:personal_access_token, user: user)] }
  end

  before do
    stub_licensed_features(epics: true)
  end

  def api(path, user = nil, **options)
    pat = shared_pats[user&.id]
    return super if pat.nil? || options.except(:version).any?

    super(path, personal_access_token: pat, **options)
  end

  context 'when the user can read the work item' do
    context 'when work item is created at the group level' do
      let(:global_id) { group_work_item.to_gid.to_s }

      it 'returns false in the archived field and fields based on license availability', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(work_item_data).to include(
          'id' => group_work_item.to_gid.to_s,
          'iid' => group_work_item.iid.to_s,
          'archived' => false
        )
        expect(work_item_data['userPermissions']['blockedWorkItems']).to be(true)
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_work_item do
        let(:user) { guest }
        let(:boundary_object) { group }
        # Scalar fields only, so that the example is about the boundary of the work item itself.
        let(:work_item_fields) { 'id iid title' }
        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      end

      context 'without group level work item license' do
        before do
          stub_licensed_features(epics: false)
        end

        it 'returns nil' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data).to be_blank
          expect(graphql_errors.first["message"]).to eq(
            "The resource that you are attempting to access does not exist or you don't have " \
              "permission to perform this action"
          )
        end
      end
    end

    context "for showPlanUpgradePromotion field" do
      context "when the namespace is in a paid plan" do
        before do
          post_graphql(query, current_user: current_user)
        end

        it "returns false" do
          expect(work_item_data).to include('showPlanUpgradePromotion' => false)
        end
      end

      context "when the namespace is in a free plan" do
        before do
          stub_licensed_features(epics: false)
          post_graphql(query, current_user: current_user)
        end

        it "returns true" do
          expect(work_item_data).to include('showPlanUpgradePromotion' => true)
        end
      end
    end

    context 'for blockedByCount and blockingCount fields' do
      # Not frozen, so creating a `blocks` link can update their `blocking_issues_count`.
      let_it_be_with_reload(:work_item) { create(:work_item, project: project) }
      let_it_be_with_reload(:blocking_item) { create(:work_item, project: project) }
      let_it_be(:blocked_item) { create(:work_item, project: project) }

      before_all do
        create(:work_item_link, source: work_item, target: blocked_item, link_type: 'blocks')
        create(:work_item_link, source: blocking_item, target: work_item, link_type: 'blocks')
      end

      context 'when requested on the work item' do
        let(:work_item_fields) { 'blockedByCount blockingCount' }

        it 'returns the counts' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data).to include('blockedByCount' => 1, 'blockingCount' => 1)
        end
      end

      context 'when requested on linked items' do
        let(:work_item_fields) do
          <<~GRAPHQL
            features {
              linkedItems {
                linkedItems {
                  nodes {
                    workItem {
                      id
                      blockedByCount
                      blockingCount
                    }
                  }
                }
              }
            }
          GRAPHQL
        end

        let(:linked_work_items) do
          work_item_data.dig('features', 'linkedItems', 'linkedItems', 'nodes').pluck('workItem')
        end

        it 'returns the counts for each linked item', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect_graphql_errors_to_be_empty
          expect(linked_work_items).to contain_exactly(
            { 'id' => blocked_item.to_gid.to_s, 'blockedByCount' => 1, 'blockingCount' => 0 },
            { 'id' => blocking_item.to_gid.to_s, 'blockedByCount' => 0, 'blockingCount' => 1 }
          )
        end

        it 'avoids N+1 queries', :use_sql_query_cache do
          post_graphql(query, current_user: current_user) # warmup
          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, current_user: current_user)
          end

          create_list(:work_item, 2, project: project) do |item|
            create(:work_item_link, source: work_item, target: item, link_type: 'blocks')
            create(:work_item_link, source: blocking_item, target: item, link_type: 'blocks')
          end

          expect { post_graphql(query, current_user: current_user) }.to issue_same_number_of_queries_as(control)
          expect_graphql_errors_to_be_empty
        end
      end
    end

    context 'when querying features' do
      let_it_be(:public_group) { create(:group, :public) }
      let_it_be(:public_project) { create(:project, :public, group: public_group, creator: developer) }
      let_it_be(:public_work_item) { create(:work_item, project: public_project) }
      let_it_be(:epic) { create(:work_item, :epic, namespace: group, author: developer) }

      describe 'iteration widget' do
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              iteration {
                iteration {
                  id
                }
              }
            }
          GRAPHQL
        end

        context 'when iterations feature is licensed' do
          before do
            stub_licensed_features(iterations: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns widget information' do
            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'iteration' => {
                  'iteration' => {
                    'id' => work_item.iteration.to_global_id.to_s
                  }
                }
              }
            )
          end
        end

        context 'when iteration feature is unlicensed' do
          before do
            stub_licensed_features(iterations: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns without iteration' do
            expect(work_item_data['features']['iteration']).to be_nil
          end
        end
      end

      describe 'progress widget' do
        let_it_be(:objective) { create(:work_item, :objective, project: project) }
        let_it_be(:progress) { create(:progress, work_item: objective) }
        let(:global_id) { objective.to_gid.to_s }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              progress {
                progress
                updatedAt
                currentValue
                startValue
                endValue
              }
            }
          GRAPHQL
        end

        context 'when okrs feature is licensed' do
          before do
            stub_licensed_features(okrs: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns widget information' do
            expect(objective&.work_item_type&.base_type).to match('objective')
            expect(work_item_data).to include(
              'id' => objective.to_gid.to_s,
              'features' => {
                'progress' => {
                  'progress' => objective.progress.progress,
                  'updatedAt' => objective.progress.updated_at&.iso8601,
                  'currentValue' => objective.progress.current_value,
                  'startValue' => objective.progress.start_value,
                  'endValue' => objective.progress.end_value
                }
              }
            )
          end
        end

        context 'when okrs feature is unlicensed' do
          before do
            stub_licensed_features(okrs: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns without progress' do
            expect(objective&.work_item_type&.base_type).to match('objective')
            expect(work_item_data['features']['progress']).to be_nil
          end
        end
      end

      describe 'weight widget' do
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              weight {
                weight
                rolledUpWeight
              }
            }
          GRAPHQL
        end

        context 'when issuable weights is licensed' do
          before do
            stub_licensed_features(issue_weights: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns widget information' do
            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'weight' => {
                  'weight' => work_item.weight,
                  'rolledUpWeight' => nil
                }
              }
            )
          end
        end

        context 'when issuable weights is unlicensed' do
          before do
            stub_licensed_features(issue_weights: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns without weight' do
            expect(work_item_data['features']['weight']).to be_nil
          end
        end
      end

      describe 'agent_plan widget' do
        let_it_be_with_reload(:agent_plan) { create(:work_item_agent_plan, work_item: work_item, content: 'plan') }

        let(:work_item_fields) do
          <<~GRAPHQL
            widgets { type }
            features { agentPlan { content } }
          GRAPHQL
        end

        before do
          stub_licensed_features(ai_workflows: true)
        end

        describe 'workplan questions' do
          let(:current_user) { developer }
          let(:work_item_fields) do
            <<~GRAPHQL
              features { agentPlan { openQuestionsCount questions { nodes { noteId discussionId answered } } } }
            GRAPHQL
          end

          let(:questions) { work_item_data.dig('features', 'agentPlan', 'questions', 'nodes') }
          let(:open_count) { work_item_data.dig('features', 'agentPlan', 'openQuestionsCount') }

          def workplan_flow(status, **attributes)
            create(:duo_workflows_workflow, status, work_item: work_item, project: project,
              workflow_definition: 'workplan/v1', **attributes)
          end

          def flow_question(workflow)
            payload = { type: 'closed', options: [{ id: 'okta', label: 'Okta' }] }.to_json
            body = "Which auth provider?\n\n```json:duo-question\n#{payload}\n```"

            create(:discussion_note_on_work_item, noteable: work_item, project: project, note: body).tap do |note|
              create(:duo_workflows_workflow_note, workflow: workflow, note: note)
            end
          end

          def resolve(question)
            Note.find(question.id).discussion.resolve!(developer)
          end

          def question_node(question, answered:)
            {
              'noteId' => question.to_gid.to_s,
              'discussionId' => ::Gitlab::GlobalId.build(model_name: 'Discussion', id: question.discussion_id).to_s,
              'answered' => answered
            }
          end

          context 'when the latest workplan flow is waiting for input' do
            let_it_be(:question) { flow_question(workplan_flow(:input_required, user: developer)) }

            it 'returns the question as unanswered', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(questions).to contain_exactly(question_node(question, answered: false))
              expect(open_count).to eq(1)
            end

            context 'when the question thread is resolved' do
              before do
                resolve(question)
              end

              it 'returns the question as answered', :aggregate_failures do
                post_graphql(query, current_user: current_user)

                expect(questions).to contain_exactly(question_node(question, answered: true))
                expect(open_count).to eq(0)
              end
            end

            context 'with questions from several runs' do
              let_it_be(:later_question) { flow_question(workplan_flow(:input_required, user: developer)) }

              before do
                resolve(question)
              end

              it 'returns every question oldest first', :aggregate_failures do
                post_graphql(query, current_user: current_user)

                expect(questions).to eq([
                  question_node(question, answered: true),
                  question_node(later_question, answered: false)
                ])
                expect(open_count).to eq(1)
              end
            end

            it 'does not issue more queries as questions and runs are added' do
              resolve(question)
              post_graphql(query, current_user: current_user)

              control = ActiveRecord::QueryRecorder.new do
                post_graphql(query, current_user: current_user)
              end

              resolve(flow_question(workplan_flow(:stopped)))
              resolve(flow_question(workplan_flow(:input_required)))
              flow_question(workplan_flow(:input_required))

              expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
            end

            describe 'the user permissions on a question' do
              let(:work_item_fields) do
                <<~GRAPHQL
                  features { agentPlan { questions { nodes { userPermissions { resolveNote } } } } }
                GRAPHQL
              end

              let(:resolve_note) { questions.map { |node| node.dig('userPermissions', 'resolveNote') } }

              context 'when the user can resolve the question' do
                it 'returns resolveNote as true' do
                  post_graphql(query, current_user: current_user)

                  expect(resolve_note).to eq([true])
                end
              end

              context 'when the user can update the work item but not resolve the question' do
                let(:current_user) { create(:user, planner_of: group) }

                it 'returns resolveNote as false' do
                  post_graphql(query, current_user: current_user)

                  expect(resolve_note).to eq([false])
                end
              end

              it 'does not issue more queries as questions are added' do
                post_graphql(query, current_user: current_user)
                control = ActiveRecord::QueryRecorder.new do
                  post_graphql(query, current_user: current_user)
                end

                flow_question(workplan_flow(:input_required))
                flow_question(workplan_flow(:input_required))

                expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
              end
            end

            # Read through `widgets` rather than `features`: `WorkItemFeatures` has no granular
            # directive yet (config/authz/graphql/authorization_todo.txt), so it denies every
            # granular token and nulls the whole query.
            context 'when a granular token reads the questions' do
              let(:work_item_fields) do
                <<~GRAPHQL
                  widgets(onlyTypes: [AGENT_PLAN]) {
                    ... on WorkItemWidgetAgentPlan { questions { nodes { noteId } } }
                  }
                GRAPHQL
              end

              it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
                [:read_work_item] do
                let(:user) { developer }
                let(:boundary_object) { project }
                let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
                let(:skipped_data_path) { [:work_item, :widgets, 0, :questions, :nodes] }
              end
            end
          end

          context 'when the latest workplan flow failed' do
            let_it_be(:question) { flow_question(workplan_flow(:failed, user: developer)) }

            it 'returns the question as unanswered', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(questions).to contain_exactly(question_node(question, answered: false))
              expect(open_count).to eq(1)
            end
          end

          context 'when the work item has no workplan flow' do
            it 'returns no questions', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(questions).to be_nil
              expect(open_count).to be_nil
            end
          end

          context 'when the work item is at the group level' do
            let(:global_id) { group_work_item.to_gid.to_s }

            before do
              stub_licensed_features(epics: true, ai_workflows: true)
            end

            it 'returns no questions', :aggregate_failures do
              post_graphql(query, current_user: current_user)

              expect(questions).to be_nil
              expect(open_count).to be_nil
            end
          end
        end

        shared_examples 'agent_plan widget is hidden' do
          it 'excludes the agent_plan widget from the widgets collection and features.agentPlan',
            :aggregate_failures do
            post_graphql(query, current_user: current_user)

            widget_types = Array(work_item_data&.fetch('widgets', nil)).filter_map { |w| w['type'] }
            expect(widget_types).not_to include('AGENT_PLAN')
            expect(work_item_data&.dig('features', 'agentPlan')).to be_nil
          end
        end

        context 'when current user is developer' do
          let(:current_user) { developer }

          it 'includes the agent_plan widget in the widgets collection and via features.agentPlan',
            :aggregate_failures do
            post_graphql(query, current_user: current_user)

            widget_types = Array(work_item_data['widgets']).filter_map { |w| w['type'] }
            expect(widget_types).to include('AGENT_PLAN')
            expect(work_item_data.dig('features', 'agentPlan')).to include('content' => 'plan')
          end

          it 'tracks the agent plan read' do
            expect { post_graphql(query, current_user: current_user) }
              .to trigger_internal_events('work_item_agent_plan_read')
              .with(
                category: 'Gitlab::WorkItems::Instrumentation::TrackingService',
                user: current_user,
                project: project,
                namespace: project.project_namespace,
                additional_properties: {
                  label: 'Issue', property: 'Developer', source: 'api', work_item_id: work_item.id
                }
              )
          end

          context 'when the cached Markdown version is outdated' do
            let(:current_version) { Gitlab::MarkdownCache.cached_markdown_version_for_write(local_version: nil) }
            let(:old_html) { '<p><b>plan</b></p>' }

            let(:work_item_fields) do
              <<~GRAPHQL
                features { agentPlan { content contentHtml } }
              GRAPHQL
            end

            before do
              allow(Gitlab::MarkdownCache).to receive(:latest_cached_markdown_version).and_return(current_version)

              agent_plan.content_file.store!(
                CarrierWave::SanitizedFile.new(
                  tempfile: StringIO.new(
                    Gitlab::Json.dump('content' => '**plan**', 'content_html' => old_html)
                  ),
                  filename: agent_plan[:content_file],
                  content_type: 'application/json'
                )
              )
              agent_plan.update_column(:cached_markdown_version, current_version - 1)
            end

            it 'refreshes and persists stale HTML on read', :aggregate_failures do
              stored = WorkItems::AgentPlan.find(agent_plan.work_item_id)
              expect(stored.content_html).to eq(old_html)
              expect(stored.cached_markdown_version).to eq(current_version - 1)

              post_graphql(query, current_user: current_user)

              agent_plan_data = work_item_data.dig('features', 'agentPlan')
              expect(agent_plan_data['content']).to eq('**plan**')
              expect(agent_plan_data['contentHtml']).to include('plan</strong>')

              reloaded = WorkItems::AgentPlan.find(agent_plan.work_item_id)
              expect(reloaded.content).to eq('**plan**')
              expect(reloaded.content_html).to include('plan</strong>')
              expect(reloaded.cached_markdown_version).to eq(current_version)
            end
          end
        end

        context 'when current user is guest' do
          let(:current_user) { guest }

          it_behaves_like 'agent_plan widget is hidden'
        end

        context 'when current user is a guest who authored the work item' do
          let_it_be(:authored_work_item) { create(:work_item, project: project, author: guest) }

          let(:current_user) { guest }
          let(:global_id) { authored_work_item.to_gid.to_s }

          before_all do
            create(:work_item_agent_plan, work_item: authored_work_item, content: 'plan')
          end

          it_behaves_like 'agent_plan widget is hidden'
        end

        context 'when current user is a guest assigned to the work item' do
          let_it_be(:assigned_work_item) { create(:work_item, project: project, assignees: [guest]) }

          let(:current_user) { guest }
          let(:global_id) { assigned_work_item.to_gid.to_s }

          before_all do
            create(:work_item_agent_plan, work_item: assigned_work_item, content: 'plan')
          end

          it_behaves_like 'agent_plan widget is hidden'
        end

        context 'when current user is planner' do
          let_it_be(:planner) { create(:user, planner_of: group) }

          let(:current_user) { planner }

          it 'includes the agent_plan widget in the widgets collection' do
            post_graphql(query, current_user: current_user)

            widget_types = Array(work_item_data['widgets']).filter_map { |w| w['type'] }
            expect(widget_types).to include('AGENT_PLAN')
          end
        end

        context 'when current user is anonymous' do
          let_it_be(:public_agent_plan) do
            create(:work_item_agent_plan, work_item: public_work_item, content: 'plan')
          end

          let(:current_user) { nil }
          let(:global_id) { public_work_item.to_gid.to_s }

          it 'reads the work item but omits the agent_plan widget from widgets and features.agentPlan',
            :aggregate_failures do
            post_graphql(query, current_user: current_user)

            widget_types = Array(work_item_data&.fetch('widgets', nil)).filter_map { |w| w['type'] }
            expect(widget_types).to be_present
            expect(widget_types).not_to include('AGENT_PLAN')
            expect(work_item_data.dig('features', 'agentPlan')).to be_nil
          end
        end

        describe 'readiness_score field' do
          let(:current_user) { developer }
          let(:work_item_fields) do
            <<~GRAPHQL
              features { agentPlan { readinessScore } }
            GRAPHQL
          end

          context 'when readiness_score is set' do
            before do
              agent_plan.update!(readiness_score: 72)
            end

            it 'returns the readiness_score' do
              post_graphql(query, current_user: current_user)

              expect(work_item_data.dig('features', 'agentPlan', 'readinessScore')).to eq(72)
            end
          end

          context 'when readiness_score is nil' do
            before do
              agent_plan.update!(readiness_score: nil)
            end

            it 'returns null' do
              post_graphql(query, current_user: current_user)

              expect(work_item_data.dig('features', 'agentPlan', 'readinessScore')).to be_nil
            end
          end
        end
      end

      describe 'decision_log widget' do
        let_it_be(:resolving_note) { create(:note, noteable: work_item, project: project) }
        let_it_be(:description_version) { create(:description_version, issue: work_item, description: 'New text') }
        let_it_be(:decision) do
          create(:work_item_decision, :resolved, work_item: work_item,
            description: 'Context for the question', resolution_rationale: 'Chosen for consistency',
            resolving_note: resolving_note, source_link: 'https://docs.google.com/document/d/abc123',
            description_version: description_version)
        end

        let_it_be(:selected_option) { create(:work_item_decision_option, :selected, decision: decision) }
        let_it_be(:other_option) { create(:work_item_decision_option, decision: decision, content: 'Use Redis') }

        let(:work_item_fields) do
          <<~GRAPHQL
            widgets {
              type
              ... on WorkItemWidgetDecisionLog {
                decisions {
                  nodes {
                    id
                    question
                    title
                    description
                    resolutionRationale
                    state
                    resolvedAt
                    archivedAt
                    noteUrl
                    discussionId
                    sourceLink
                    resolvingNoteId
                    author { id name }
                    resolvedBy { id name avatarUrl }
                    descriptionVersion { id description }
                    options { nodes { id content description recommended selected } }
                  }
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(ai_workflows: true)
        end

        def decision_log_widget
          Array(work_item_data&.fetch('widgets', nil)).find { |widget| widget['type'] == 'DECISION_LOG' }
        end

        context 'with a task work item' do
          let_it_be(:task_work_item) { create(:work_item, :task, project: project) }
          let_it_be(:task_decision) { create(:work_item_decision, work_item: task_work_item, author: developer) }

          let(:current_user) { developer }
          let(:global_id) { task_work_item.to_gid.to_s }

          it 'exposes the widget with its decisions' do
            post_graphql(query, current_user: current_user)

            expect(decision_log_widget.dig('decisions', 'nodes')).to contain_exactly(
              a_hash_including('id' => task_decision.to_gid.to_s, 'title' => task_decision.title)
            )
          end
        end

        context 'when current user is developer' do
          let(:current_user) { developer }

          it 'returns the decisions with their options' do
            post_graphql(query, current_user: current_user)

            decision_data = decision_log_widget.dig('decisions', 'nodes').first

            expect(decision_data).to include(
              'id' => decision.to_gid.to_s,
              'question' => decision.title,
              'title' => decision.title,
              'description' => 'Context for the question',
              'resolutionRationale' => 'Chosen for consistency',
              'state' => 'RESOLVED',
              'archivedAt' => nil,
              'noteUrl' => ::Gitlab::UrlBuilder.build(resolving_note),
              'sourceLink' => 'https://docs.google.com/document/d/abc123',
              'resolvingNoteId' => resolving_note.to_gid.to_s
            )
            expect(decision_data['resolvedAt']).to be_present
            expect(decision_data.dig('author', 'id')).to eq(decision.author.to_gid.to_s)
            expect(decision_data['resolvedBy']).to include('id' => decision.resolved_by.to_gid.to_s)
            expect(decision_data['resolvedBy']).to have_key('avatarUrl')
            expect(decision_data['descriptionVersion']).to eq(
              'id' => description_version.to_gid.to_s, 'description' => 'New text'
            )
            expect(decision_data.dig('options', 'nodes')).to contain_exactly(
              a_hash_including('id' => selected_option.to_gid.to_s, 'selected' => true),
              a_hash_including('id' => other_option.to_gid.to_s, 'content' => 'Use Redis', 'selected' => false)
            )
          end

          it 'avoids N+1 queries as decisions are added', :use_sql_query_cache do
            # A fresh user per request keeps first-sign-in bookkeeping queries
            # symmetric, so they can't mask per-decision query growth
            first_developer = create(:user, developer_of: project)
            second_developer = create(:user, developer_of: project)

            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: first_developer)
            end

            3.times do
              decision = create(:work_item_decision, :resolved, work_item: work_item,
                resolving_note: create(:note, noteable: work_item, project: project),
                description_version: create(:description_version, issue: work_item))
              create(:work_item_decision_option, :selected, decision: decision)
            end

            expect { post_graphql(query, current_user: second_developer) }.not_to exceed_all_query_limit(control)
          end
        end

        context 'with an unresolved decision' do
          let(:current_user) { developer }

          let_it_be(:pending_decision) do
            create(:work_item_decision, work_item: work_item, discussion_id: SecureRandom.hex(20),
              author: developer)
          end

          let_it_be(:pending_option) { create(:work_item_decision_option, decision: pending_decision) }

          it 'returns null resolution fields' do
            post_graphql(query, current_user: current_user)

            nodes = decision_log_widget.dig('decisions', 'nodes')
            pending_data = nodes.find { |node| node['id'] == pending_decision.to_gid.to_s }

            expect(pending_data).to include(
              'question' => pending_decision.title,
              'title' => pending_decision.title,
              'discussionId' => "gid://gitlab/Discussion/#{pending_decision.discussion_id}",
              'sourceLink' => nil,
              'state' => 'ACTIVE',
              'resolvedAt' => nil,
              'archivedAt' => nil,
              'resolvedBy' => nil,
              'resolutionRationale' => nil,
              'noteUrl' => nil,
              'resolvingNoteId' => nil,
              'descriptionVersion' => nil
            )
            expect(pending_data.dig('options', 'nodes')).to contain_exactly(
              a_hash_including('id' => pending_option.to_gid.to_s, 'selected' => false)
            )
          end
        end

        context 'when filtering decisions by state' do
          let(:current_user) { developer }

          let_it_be(:archived_decision) do
            create(:work_item_decision, :archived, work_item: work_item, author: developer, resolved_by: developer)
          end

          let_it_be(:active_decision) { create(:work_item_decision, work_item: work_item, author: developer) }

          let(:work_item_fields) do
            <<~GRAPHQL
              widgets {
                type
                ... on WorkItemWidgetDecisionLog {
                  decisions(states: #{states}) {
                    nodes { id state archivedAt }
                  }
                }
              }
            GRAPHQL
          end

          context 'with a single state' do
            let(:states) { '[ARCHIVED]' }

            it 'returns only decisions in that state' do
              post_graphql(query, current_user: current_user)

              expect(decision_log_widget.dig('decisions', 'nodes')).to contain_exactly(
                a_hash_including('id' => archived_decision.to_gid.to_s, 'state' => 'ARCHIVED',
                  'archivedAt' => archived_decision.archived_at.iso8601)
              )
            end
          end

          context 'with several states' do
            let(:states) { '[ACTIVE, RESOLVED]' }

            it 'returns decisions in any of them and excludes the rest' do
              post_graphql(query, current_user: current_user)

              expect(decision_log_widget.dig('decisions', 'nodes')).to contain_exactly(
                a_hash_including('id' => active_decision.to_gid.to_s, 'state' => 'ACTIVE'),
                a_hash_including('id' => decision.to_gid.to_s, 'state' => 'RESOLVED')
              )
            end
          end

          context 'with an empty list' do
            let(:states) { '[]' }

            it 'applies no filter' do
              post_graphql(query, current_user: current_user)

              expect(decision_log_widget.dig('decisions', 'nodes').pluck('id')).to contain_exactly(
                decision.to_gid.to_s, archived_decision.to_gid.to_s, active_decision.to_gid.to_s
              )
            end
          end
        end

        context 'when the decision author was deleted' do
          let(:current_user) { developer }

          before do
            # let_it_be records are frozen; update a fresh instance
            WorkItems::Decision.find(decision.id).update!(author: nil)
          end

          it 'returns the decision with a null author' do
            post_graphql(query, current_user: current_user)

            decision_data = decision_log_widget.dig('decisions', 'nodes').first

            expect(decision_data['author']).to be_nil
            expect(decision_data['title']).to eq(decision.title)
          end
        end

        context 'when current user is guest' do
          let(:current_user) { guest }

          it 'excludes the decision_log widget from the widgets collection' do
            post_graphql(query, current_user: current_user)

            expect(decision_log_widget).to be_nil
          end
        end

        context 'when current user is a guest who authored the work item' do
          let_it_be(:authored_work_item) { create(:work_item, project: project, author: guest) }

          let(:current_user) { guest }
          let(:global_id) { authored_work_item.to_gid.to_s }

          it 'excludes the decision_log widget from the widgets collection' do
            expect(Ability.allowed?(guest, :update_work_item, authored_work_item)).to be(true)

            post_graphql(query, current_user: current_user)

            expect(decision_log_widget).to be_nil
          end
        end

        context 'when current user is anonymous' do
          let_it_be(:public_decision) { create(:work_item_decision, work_item: public_work_item, author: developer) }

          let(:current_user) { nil }
          let(:global_id) { public_work_item.to_gid.to_s }

          it 'excludes the decision_log widget from the widgets collection' do
            post_graphql(query, current_user: current_user)

            expect(decision_log_widget).to be_nil
          end
        end

        context 'when decision_log is disabled' do
          let(:current_user) { developer }

          before do
            stub_feature_flags(decision_log: false)
          end

          it 'excludes the decision_log widget from the widgets collection' do
            post_graphql(query, current_user: current_user)

            expect(decision_log_widget).to be_nil
          end
        end

        context 'when ai_workflows is not licensed' do
          let(:current_user) { developer }

          before do
            stub_licensed_features(ai_workflows: false)
          end

          it 'excludes the decision_log widget from the widgets collection' do
            post_graphql(query, current_user: current_user)

            expect(decision_log_widget).to be_nil
          end
        end

        context 'with a granular token' do
          let(:work_item_fields) { 'widgets { ... on WorkItemWidgetDecisionLog { decisions { nodes { id } } } }' }
          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
          let(:skipped_data_path) { %i[work_item widgets decisions nodes id] }
          let(:user) { developer }

          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            [:read_work_item, :read_work_item_decision] do
            let(:boundary_object) { project }
          end

          context 'with a group level work item' do
            # Private, so a token without the scope cannot fall back to public access
            let_it_be(:private_group) { create(:group, :private, developers: developer) }
            let_it_be(:group_work_item) do
              create(:work_item, :group_level, namespace: private_group, author: developer)
            end

            let_it_be(:group_decision) { create(:work_item_decision, work_item: group_work_item, author: developer) }

            let(:global_id) { group_work_item.to_gid.to_s }

            before do
              stub_licensed_features(epics: true, ai_workflows: true)
            end

            it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
              [:read_work_item, :read_work_item_decision] do
              let(:boundary_object) { private_group }
            end
          end

          context 'when reading the description version of a decision' do
            let(:work_item_fields) do
              'widgets { ... on WorkItemWidgetDecisionLog { ' \
                'decisions { nodes { descriptionVersion { description } } } } }'
            end

            let(:skipped_data_path) { %i[work_item widgets decisions nodes description_version description] }

            it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
              [:read_work_item, :read_work_item_decision] do
              let(:boundary_object) { project }
            end
          end
        end
      end

      context 'with verification status widget' do
        let_it_be(:work_item) { create(:work_item, :requirement, project: project) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              verificationStatus {
                verificationStatus
              }
            }
          GRAPHQL
        end

        context 'when requirements is licensed' do
          before do
            stub_licensed_features(requirements: true)

            post_graphql(query, current_user: current_user)
          end

          shared_examples 'response with verification status information' do
            it 'returns correct data' do
              expect(work_item_data).to include(
                'id' => work_item.to_gid.to_s,
                'features' => {
                  'verificationStatus' => {
                    'verificationStatus' => verification_status
                  }
                }
              )
            end
          end

          context 'when latest test report status is satisfied' do
            let_it_be(:test_report) do
              create(:test_report, requirement_issue: work_item, state: :passed, build: nil, author: guest)
            end

            it_behaves_like 'response with verification status information' do
              let(:verification_status) { 'satisfied' }
            end
          end

          context 'when latest test report status is failed' do
            let_it_be(:test_report) do
              create(:test_report, requirement_issue: work_item, state: :failed, build: nil, author: guest)
            end

            it_behaves_like 'response with verification status information' do
              let(:verification_status) { 'failed' }
            end
          end

          context 'with no test report' do
            it_behaves_like 'response with verification status information' do
              let(:verification_status) { 'unverified' }
            end
          end
        end

        context 'when requirements is unlicensed' do
          before do
            stub_licensed_features(requirements: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns no work item data' do
            expect(work_item_data).to be_blank
          end
        end
      end

      describe 'status widget' do
        let_it_be(:namespace) { group }
        let_it_be(:custom_status) { create(:work_item_custom_status) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              status {
                status {
                  id
                  name
                  iconName
                  color
                  position
                }
              }
            }
          GRAPHQL
        end

        shared_examples 'work item with status widget' do
          context 'when feature is licensed' do
            before do
              stub_licensed_features(work_item_status: true)
            end

            context 'with current status' do
              context 'with system-defined status' do
                let_it_be(:current_status) do
                  create(:work_item_current_status, :system_defined, work_item: work_item)
                end

                it 'returns system-defined status data' do
                  post_graphql(query, current_user: current_user)

                  expect(work_item_data).to include(
                    'id' => work_item.to_gid.to_s,
                    'features' => {
                      'status' => {
                        'status' => {
                          'id' => 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
                          'name' => 'To do',
                          'iconName' => 'status-waiting',
                          'color' => "#737278",
                          'position' => 0
                        }
                      }
                    }
                  )
                end
              end

              context 'with custom status' do
                let!(:lifecycle) do
                  create(:work_item_custom_lifecycle, namespace: namespace, default_open_status: custom_status)
                end

                before do
                  create(:work_item_type_custom_lifecycle,
                    lifecycle: lifecycle, work_item_type: work_item.work_item_type, namespace: namespace)
                end

                it 'returns custom status data' do
                  current_status = create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: work_item)

                  post_graphql(query, current_user: current_user)

                  expect(work_item_data).to include(
                    'id' => work_item.to_gid.to_s,
                    'features' => {
                      'status' => {
                        'status' => {
                          'id' => current_status.custom_status.to_gid.to_s,
                          'name' => custom_status.name,
                          'iconName' => 'status-waiting',
                          'color' => "#737278",
                          'position' => 0
                        }
                      }
                    }
                  )
                end

                context 'when mapping exists' do
                  let_it_be(:custom_status) { create(:work_item_custom_status, namespace: namespace) }
                  let_it_be(:new_custom_status) do
                    create(:work_item_custom_status,
                      namespace: namespace,
                      converted_from_system_defined_status_identifier: nil
                    )
                  end

                  before do
                    create(:work_item_custom_lifecycle_status, lifecycle: lifecycle, status: new_custom_status)
                    create(:work_item_custom_status_mapping,
                      namespace: namespace,
                      work_item_type: work_item.work_item_type,
                      old_status: custom_status,
                      new_status: new_custom_status
                    )
                    create(:work_item_current_status, :custom, custom_status: custom_status, work_item: work_item)
                  end

                  it 'returns mapped custom status data' do
                    post_graphql(query, current_user: current_user)

                    expect(work_item_data).to include(
                      'id' => work_item.to_gid.to_s,
                      'features' => {
                        'status' => {
                          'status' => {
                            'id' => new_custom_status.to_gid.to_s,
                            'name' => new_custom_status.name,
                            'iconName' => new_custom_status.icon_name,
                            'color' => new_custom_status.color,
                            'position' => 0
                          }
                        }
                      }
                    )
                  end
                end
              end
            end

            context 'without current status' do
              it 'returns default status data' do
                post_graphql(query, current_user: current_user)

                expect(work_item_data).to include(
                  'id' => work_item.to_gid.to_s,
                  'features' => {
                    'status' => {
                      'status' => {
                        'id' => 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
                        'name' => 'To do',
                        'iconName' => 'status-waiting',
                        'color' => "#737278",
                        'position' => 0
                      }
                    }
                  }
                )
              end
            end

            context 'without authorized access' do
              let(:current_user) { nil }

              it 'returns nil' do
                post_graphql(query, current_user: current_user)

                expect(work_item_data).to be_blank
                expect(graphql_errors.first["message"]).to eq(
                  "The resource that you are attempting to access does not exist or you don't have " \
                    "permission to perform this action"
                )
              end
            end
          end

          context 'when feature is unlicensed' do
            before do
              stub_licensed_features(work_item_status: false, epics: true)

              post_graphql(query, current_user: current_user)
            end

            it 'does not return status widget' do
              expect(work_item_data['features']['status']).to be_nil
            end
          end
        end

        context 'with task' do
          let_it_be(:work_item) { create(:work_item, :task, project: project) }

          it_behaves_like 'work item with status widget'
        end

        context 'with issue' do
          let_it_be(:work_item) { create(:work_item, :issue, project: project) }

          it_behaves_like 'work item with status widget'
        end
      end

      describe 'escalation policy widget' do
        let_it_be(:incident_type) { build(:work_item_system_defined_type, :incident) }
        let_it_be(:work_item) { create(:work_item, project: project, work_item_type: incident_type) }
        let_it_be(:escalation_status) do
          create(:incident_management_issuable_escalation_status, :paging, issue: work_item)
        end

        let(:current_user) { developer }
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            widgets {
              type
              ... on WorkItemWidgetEscalationPolicy {
                escalationPolicy {
                  id
                  name
                }
              }
            }
            features {
              escalationPolicy {
                escalationPolicy {
                  id
                  name
                }
              }
            }
          GRAPHQL
        end

        let(:expected_policy) do
          { 'id' => escalation_status.policy.to_gid.to_s, 'name' => escalation_status.policy.name }
        end

        context 'when escalation policies are licensed' do
          before do
            stub_licensed_features(oncall_schedules: true, escalation_policies: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns widget information' do
            expect(work_item_data['widgets']).to include(
              hash_including('type' => 'ESCALATION_POLICY', 'escalationPolicy' => expected_policy)
            )
            expect(work_item_data['features']).to include(
              'escalationPolicy' => { 'escalationPolicy' => expected_policy }
            )
          end

          context 'when the user cannot read escalation policies' do
            let(:current_user) { guest }

            it 'returns a null escalation policy' do
              expect(work_item_data['widgets']).to include(
                hash_including('type' => 'ESCALATION_POLICY', 'escalationPolicy' => nil)
              )
            end
          end
        end

        context 'when escalation policies are not licensed' do
          before do
            stub_licensed_features(oncall_schedules: true, escalation_policies: false)

            post_graphql(query, current_user: current_user)
          end

          it 'does not return the widget' do
            expect(work_item_data['widgets']).not_to include(hash_including('type' => 'ESCALATION_POLICY'))
            expect(work_item_data['features']).to include('escalationPolicy' => nil)
          end
        end
      end

      describe 'health status widget' do
        let_it_be_with_reload(:work_item) { create(:work_item, :epic, namespace: group, author: developer) }
        let_it_be(:sub_issue) do
          create(:work_item, :issue, :closed, project: project, health_status: :on_track)
        end

        let_it_be(:sub_issue_2) { create(:work_item, :issue, project: project, health_status: :at_risk) }
        let_it_be(:sub_task) do
          create(:work_item, :task, project: project, health_status: :needs_attention)
        end

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              healthStatus {
                healthStatus
                rolledUpHealthStatus {
                  healthStatus
                  count
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(epics: true, issuable_health_status: true)

          work_item.update_attribute(:health_status, :at_risk)

          create(:parent_link, work_item_parent: work_item, work_item: sub_issue)
          create(:parent_link, work_item_parent: work_item, work_item: sub_issue_2)
          create(:parent_link, work_item_parent: sub_issue, work_item: sub_task)

          post_graphql(query, current_user: current_user)
        end

        it 'returns health status widget information' do
          expect(work_item_data).to include(
            'id' => work_item.to_gid.to_s,
            'features' => {
              'healthStatus' => {
                'healthStatus' => 'atRisk',
                'rolledUpHealthStatus' => match_array([
                  { 'healthStatus' => 'onTrack', 'count' => 0 },
                  { 'healthStatus' => 'needsAttention', 'count' => 1 },
                  { 'healthStatus' => 'atRisk', 'count' => 1 }
                ])
              }
            }
          )
        end
      end

      describe 'test reports widget' do
        let_it_be(:work_item) { create(:work_item, :requirement, project: project) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              testReports {
                testReports {
                  nodes {
                    id
                  }
                }
              }
            }
          GRAPHQL
        end

        context 'when requirements is licensed' do
          let_it_be(:test_report1) { create(:test_report, requirement_issue: work_item, build: nil, author: guest) }
          let_it_be(:test_report2) { create(:test_report, requirement_issue: work_item, build: nil, author: guest) }

          before do
            stub_licensed_features(requirements: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns correct widget data' do
            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'testReports' => {
                  'testReports' => {
                    'nodes' => array_including(
                      { 'id' => test_report1.to_global_id.to_s },
                      { 'id' => test_report2.to_global_id.to_s }
                    )
                  }
                }
              }
            )
          end
        end

        context 'when requirements is not licensed' do
          before do
            post_graphql(query, current_user: current_user)
          end

          it 'returns no work item data' do
            expect(work_item_data).to be_blank
          end
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :read_work_item do
          let_it_be(:test_report) { create(:test_report, requirement_issue: work_item, build: nil, author: guest) }

          let(:user) { guest }
          let(:boundary_object) { project }
          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
          let(:skipped_data_path) { [:work_item, :features, :test_reports, :test_reports, :nodes, 0, :id] }

          before do
            stub_licensed_features(requirements: true)
          end
        end
      end

      describe 'labels widget' do
        let_it_be(:labels) { create_list(:label, 2, project: project) }
        let_it_be(:work_item) { create(:work_item, project: project, labels: labels) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              labels {
                allowsScopedLabels
                labels {
                  nodes {
                    id
                    title
                  }
                }
              }
            }
          GRAPHQL
        end

        where(:has_scoped_labels_license) do
          [true, false]
        end

        with_them do
          it 'returns widget information' do
            stub_licensed_features(scoped_labels: has_scoped_labels_license)

            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'labels' => {
                  'allowsScopedLabels' => has_scoped_labels_license,
                  'labels' => {
                    'nodes' => match_array(
                      labels.map { |a| { 'id' => a.to_gid.to_s, 'title' => a.title } }
                    )
                  }
                }
              }
            )
          end
        end
      end

      describe 'legacy requirement widget' do
        let_it_be(:work_item) { create(:work_item, :requirement, project: project) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              requirementLegacy {
                legacyIid
              }
            }
          GRAPHQL
        end

        context 'when requirements is licensed' do
          before do
            stub_licensed_features(requirements: true)

            post_graphql(query, current_user: current_user)
          end

          it 'returns correct data' do
            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'requirementLegacy' => {
                  'legacyIid' => work_item.requirement.iid
                }
              }
            )
          end
        end

        context 'when requirements is unlicensed' do
          before do
            stub_licensed_features(requirements: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns no work item data' do
            expect(work_item_data).to be_blank
          end
        end
      end

      describe 'notes widget' do
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              notes {
                system: discussions(filter: ONLY_ACTIVITY, first: 10) { nodes { id  notes { nodes { id system internal body } } } },
                comments: discussions(filter: ONLY_COMMENTS, first: 10) { nodes { id  notes { nodes { id system internal body } } } },
                all_notes: discussions(filter: ALL_NOTES, first: 10) { nodes { id  notes { nodes { id system internal body } } } }
              }
            }
          GRAPHQL
        end

        let(:notes_widget) { graphql_dig_at(work_item_data, :features, :notes) }

        it 'fetches notes that require gitaly call to parse note' do
          # this 9 digit long weight triggers a gitaly call when parsing the system note
          create(:resource_weight_event, user: current_user, issue: work_item, weight: 123456789)

          post_graphql(query, current_user: current_user)

          expect_graphql_errors_to_be_empty
        end

        context 'when work item is associated with a group' do
          let_it_be_with_reload(:group_work_item_note) do
            create(:note, noteable: group_work_item, author: developer, project: nil)
          end

          let(:global_id) { group_work_item.to_gid.to_s }
          let(:work_item_fields) do
            <<~GRAPHQL
              id
              features {
                notes {
                  discussions(filter: ONLY_COMMENTS, first: 10) {
                    nodes {
                      id
                      notes {
                        nodes {
                          id
                          body
                          maxAccessLevelOfAuthor
                          authorIsContributor
                          awardEmoji {
                            nodes {
                              name
                              user {
                                name
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            GRAPHQL
          end

          before_all do
            create(:award_emoji, awardable: group_work_item_note, name: 'rocket', user: developer)
          end

          it 'returns notes for the group work item and enforces read_note and read_emoji authorization',
            :aggregate_failures do
            allow(Ability).to receive(:allowed?).and_call_original
            expect(Ability).to receive(:allowed?).with(
              current_user, :read_note, anything
            ).at_least(:once).and_call_original
            expect(Ability).to receive(:allowed?).with(
              current_user, :read_emoji, anything
            ).at_least(:once).and_call_original

            post_graphql(query, current_user: current_user)

            notes = graphql_dig_at(notes_widget['discussions'], :nodes).flat_map { |d| d['notes']['nodes'] }

            expect(notes).to contain_exactly(
              hash_including('body' => group_work_item_note.note)
            )
          end
        end

        context 'when fetching description version diffs' do
          shared_examples 'description change diff' do |description_diffs_enabled: true|
            it 'returns previous description change diff' do
              post_graphql(query, current_user: developer)

              # check that system note is added
              note = find_note(work_item, 'changed the description') # system note about changed description
              expect(work_item.reload.description).to eq('updated description')
              expect(note.note).to eq('changed the description')

              # check that diff is returned
              system_notes = graphql_dig_at(notes_widget["system"], :nodes)
              description_changed_note = graphql_dig_at(system_notes.first["notes"], :nodes).first
              description_version = graphql_dig_at(description_changed_note['systemNoteMetadata'], :descriptionVersion)

              id = GitlabSchema.parse_gid(description_version['id'], expected_type: ::DescriptionVersion).model_id
              diff = description_version['diff']
              diff_path = description_version['diffPath']
              delete_path = description_version['deletePath']
              can_delete = description_version['canDelete']
              deleted = description_version['deleted']
              description_diff_available = description_changed_note['systemNoteMetadata']['descriptionDiffAvailable']

              if description_diffs_enabled
                expect(diff).to eq("<span class=\"idiff addition\">updated description</span>")
                expect(diff_path).to eq(expected_diff_path(id))
                expect(delete_path).to eq(expected_delete_path(id))
                expect(can_delete).to be true
                expect(description_diff_available).to be true
              else
                expect(diff).to be_nil
                expect(diff_path).to be_nil
                expect(delete_path).to be_nil
                expect(can_delete).to be_nil
                expect(description_diff_available).to be false
              end

              expect(deleted).to be false
            end

            def url_helper
              ::Gitlab::Routing.url_helpers
            end

            def expected_diff_path(id)
              if work_item.project.blank?
                url_helper.description_diff_group_work_item_path(work_item.resource_parent, work_item.iid, id)
              else
                url_helper.description_diff_project_issue_path(work_item.resource_parent, work_item.iid, id)
              end
            end

            def expected_delete_path(id)
              if work_item.project.blank?
                url_helper.delete_description_version_group_work_item_path(work_item.resource_parent, work_item.iid, id)
              else
                url_helper.delete_description_version_project_issue_path(work_item.resource_parent, work_item.iid, id)
              end
            end

            def find_note(work_item, starting_with)
              work_item.notes.find do |note|
                break note if note && note.note.start_with?(starting_with)
              end
            end
          end

          let_it_be_with_reload(:work_item) { create(:work_item, project: project) }

          let(:work_item_fields) do
            <<~GRAPHQL
              id
              features {
                notes {
                  system: discussions(filter: ONLY_ACTIVITY, first: 10) {
                    nodes {
                      id
                      notes {
                        nodes {
                          id
                          system
                          internal
                          body
                          systemNoteMetadata {
                            id
                            descriptionDiffAvailable
                            descriptionVersion {
                              id
                              diff(versionId: #{version_gid})
                              diffPath
                              deletePath
                              canDelete
                              deleted
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            GRAPHQL
          end

          let(:version_gid) { "null" }
          let(:opts) { { description: 'updated description' } }

          let(:service) do
            WorkItems::UpdateService.new(
              container: work_item.resource_parent,
              current_user: developer,
              params: opts,
              widget_params: {}
            )
          end

          before do
            service.execute(work_item)
          end

          context 'when work item belongs to a project' do
            it_behaves_like 'description change diff'

            context 'with passed description version id' do
              let(:version_gid) { "\"#{work_item.description_versions.first.to_global_id}\"" }

              it_behaves_like 'description change diff'
            end

            context 'with description_diffs disabled' do
              before do
                stub_licensed_features(description_diffs: false)
              end

              it_behaves_like 'description change diff', description_diffs_enabled: false
            end

            context 'with description_diffs enabled' do
              before do
                stub_licensed_features(description_diffs: true)
              end

              it_behaves_like 'description change diff', description_diffs_enabled: true
            end
          end

          context 'when work item belongs to a group' do
            let(:work_item) { group_work_item }

            it_behaves_like 'description change diff'
          end

          context 'when fetching descriptionDiffAvailable for several system notes' do
            let(:work_item_fields) do
              <<~GRAPHQL
                id
                features {
                  notes {
                    discussions(filter: ONLY_ACTIVITY, first: 10) {
                      nodes { notes { nodes { id systemNoteMetadata { id descriptionDiffAvailable } } } }
                    }
                  }
                }
              GRAPHQL
            end

            let(:description_diff_availabilities) do
              graphql_dig_at(work_item_data, :features, :notes, :discussions, :nodes, :notes, :nodes)
                .map { |note| note.dig('systemNoteMetadata', 'descriptionDiffAvailable') }
            end

            def update_description(description)
              WorkItems::UpdateService.new(
                container: work_item.resource_parent,
                current_user: developer,
                params: { description: description },
                widget_params: {}
              ).execute(work_item)
            end

            it 'avoids N+1 queries', :request_store, :use_sql_query_cache do
              post_graphql(query, current_user: developer)

              control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
                post_graphql(query, current_user: developer)
              end

              update_description('second description')
              update_description('third description')

              expect { post_graphql(query, current_user: developer) }.to issue_same_number_of_queries_as(control)
              expect(description_diff_availabilities).to match_array([true, true, true])
            end
          end
        end
      end

      describe 'linked items widget' do
        using RSpec::Parameterized::TableSyntax

        let_it_be(:related_item) { create(:work_item, project: project) }
        let_it_be(:blocked_item) { create(:work_item, project: project) }
        let_it_be(:blocking_item) { create(:work_item, project: project) }
        let_it_be(:link1) do
          create(:work_item_link, source: work_item, target: related_item, link_type: 'relates_to')
        end

        let_it_be(:link2) do
          create(:work_item_link, source: work_item, target: blocked_item, link_type: 'blocks')
        end

        let_it_be(:link3) do
          create(:work_item_link, source: blocking_item, target: work_item, link_type: 'blocks')
        end

        let(:filter_type) { 'RELATED' }
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              linkedItems {
                blocked
                blockedByCount
                blockingCount
                linkedItems(filter: #{filter_type}) {
                  nodes {
                    linkId
                    linkType
                    linkCreatedAt
                    linkUpdatedAt
                    workItem {
                      id
                    }
                  }
                }
              }
            }
          GRAPHQL
        end

        context 'when request is successful' do
          where(:filter_type, :item, :link, :expected) do
            'RELATED'    | ref(:related_item)  | ref(:link1) | 'relates_to'
            'BLOCKS'     | ref(:blocked_item)  | ref(:link2) | 'blocks'
            'BLOCKED_BY' | ref(:blocking_item) | ref(:link3) | 'is_blocked_by'
          end

          with_them do
            it 'returns widget information' do
              post_graphql(query, current_user: current_user)

              expect(work_item_data).to include(
                'features' => {
                  'linkedItems' => {
                    'blocked' => true,
                    'blockedByCount' => 1,
                    'blockingCount' => 1,
                    'linkedItems' => { 'nodes' => match_array(
                      [
                        hash_including(
                          'linkId' => link.to_gid.to_s, 'linkType' => expected,
                          'linkCreatedAt' => link.created_at.iso8601, 'linkUpdatedAt' => link.updated_at.iso8601,
                          'workItem' => { 'id' => item.to_gid.to_s }
                        )
                      ]
                    ) }
                  }
                }
              )
            end
          end

          it 'avoids N+1 queries', :use_sql_query_cache do
            post_graphql(query, current_user: current_user) # warmup
            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: current_user)
            end

            create_list(:work_item, 3, project: project) do |item|
              create(:work_item_link, source: item, target: work_item, link_type: 'blocks')
            end

            expect { post_graphql(query, current_user: current_user) }.to issue_same_number_of_queries_as(control)
            expect_graphql_errors_to_be_empty
          end
        end

        context 'when work item belongs to a group' do
          let(:work_item) { group_work_item }

          before do
            create(:work_item_link, source: work_item, target: related_item, link_type: 'relates_to')
            create(:work_item_link, source: work_item, target: blocked_item, link_type: 'blocks')
            create(:work_item_link, source: blocking_item, target: work_item, link_type: 'blocks')
          end

          it 'returns widget information' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'features' => {
                'linkedItems' => hash_including(
                  'blocked' => true,
                  'blockedByCount' => 1,
                  'blockingCount' => 1
                )
              }
            )
          end
        end
      end

      describe 'hierarchy widget' do
        let_it_be_with_reload(:other_group) { create(:group, :private) }
        let_it_be(:other_project) { create(:project, group: other_group) }

        let_it_be_with_reload(:ancestor3) { create(:work_item, :epic, namespace: group, author: developer) }
        let_it_be(:private_ancestor) do
          create(:work_item, :epic, namespace: other_group, work_item_parent: ancestor3)
        end

        let_it_be(:ancestor2) do
          create(:work_item, :epic, namespace: group, work_item_parent: private_ancestor, author: developer)
        end

        let_it_be(:ancestor1) do
          create(:work_item, :epic, namespace: group, work_item_parent: ancestor2, author: developer)
        end

        let_it_be(:parent_epic) do
          create(:work_item, :epic, project: project, work_item_parent: ancestor1)
        end

        let_it_be(:work_item) do
          create(:work_item, :epic, project: project, work_item_parent: parent_epic)
        end

        let_it_be(:child_issue) { add_child(work_item, :issue, project) }
        let_it_be(:child_epic) { add_child(work_item, :epic, project) }
        let_it_be(:child_epic2) { add_child(work_item, :epic, group) }
        let_it_be(:private_child) { add_child(work_item, :issue, other_project) }

        let(:children_nodes) do
          <<~GRAPHQL
            id
            webUrl
          GRAPHQL
        end

        let(:current_user) { developer }
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              hierarchy {
                parent {
                  id
                  webUrl
                }
                children { nodes { #{children_nodes} } }
                ancestors {
                  nodes {
                    id
                  }
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(
            epics: true,
            subepics: true,
            issuable_health_status: true,
            issue_weights: true,
            iterations: true
          )
        end

        it 'returns authorized widget information', quarantine: incident_url do
          # Allow higher threshold due to complex query with lookahead preloading
          allow(Gitlab::QueryLimiting).to receive(:threshold).and_return(105)
          post_graphql(query, current_user: current_user)

          base_url = Gitlab.config.gitlab.url

          expect(work_item_data).to include(
            'id' => work_item.to_gid.to_s,
            'features' => {
              'hierarchy' => {
                'parent' => {
                  'id' => parent_epic.to_gid.to_s,
                  'webUrl' => "#{base_url}/#{project.full_path}/-/work_items/#{parent_epic.iid}"
                },
                'children' => { 'nodes' => match_array(
                  [
                    hash_including(
                      'id' => child_issue.to_gid.to_s,
                      'webUrl' => "#{base_url}/#{project.full_path}/-/work_items/#{child_issue.iid}"
                    ),
                    hash_including(
                      'id' => child_epic.to_gid.to_s,
                      'webUrl' => "#{base_url}/#{project.full_path}/-/work_items/#{child_epic.iid}"
                    ),
                    hash_including(
                      'id' => child_epic2.to_gid.to_s,
                      'webUrl' => "#{base_url}/groups/#{group.full_path}/-/work_items/#{child_epic2.iid}"
                    )
                  ]) },
                'ancestors' => { 'nodes' => match_array(
                  # truncates ancestors up to the last visible one
                  [
                    hash_including('id' => ancestor2.to_gid.to_s),
                    hash_including('id' => ancestor1.to_gid.to_s),
                    hash_including('id' => parent_epic.to_gid.to_s)
                  ]
                ) }
              }
            }
          )
        end

        context 'with N+1 queries check' do
          let_it_be(:other_group2) { create(:group, :private) }
          let_it_be(:other_group3) { create(:group, :private) }
          let_it_be(:other_project2) { create(:project, :private) }

          let(:children_nodes) { licensed_widget_fields }

          before do
            [other_group, other_group2, other_group3, other_project2].each do |container|
              container.add_guest(current_user)
            end
          end

          it 'executes limited N+1 queries', :use_sql_query_cache, quarantine: incident_url do
            # Increase threshold to accommodate additional queries from test setup
            allow(Gitlab::QueryLimiting).to receive(:threshold).and_return(132)
            post_graphql(query, current_user: current_user) # warm-up

            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: current_user)
            end
            expect_graphql_errors_to_be_empty

            create(:work_item, :epic, namespace: other_group2).tap do |new_ancestor|
              ancestor3.update!(work_item_parent: new_ancestor)
            end

            child_issue = add_child(work_item, :issue, other_project2)
            add_child(child_issue, :task, other_project2)
            add_child(work_item, :epic, other_project2)
            add_child(work_item, :epic, other_group3)

            # These fields are pending optimisation
            # See https://gitlab.com/groups/gitlab-org/-/epics/18837
            fields_threshold = {
              rolled_up_counts_by_type: 0,
              depth_limit_reached_by_type: 10,
              rolled_up_health_status: 4
            }

            expect { post_graphql(query, current_user: current_user) }
              .not_to exceed_all_query_limit(control).with_threshold(fields_threshold.values.sum)
            expect_graphql_errors_to_be_empty
          end
        end

        context 'when work item belongs to a user namespace project' do
          let_it_be(:user_namespace_project) { create(:project, namespace: developer.namespace) }
          let_it_be(:ancestor) { create(:work_item, :epic, project: user_namespace_project) }
          let_it_be(:work_item) do
            create(:work_item, project: user_namespace_project, work_item_parent: ancestor)
          end

          let(:global_id) { work_item.to_gid.to_s }

          it 'returns ancestor information' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'features' => {
                'hierarchy' => hash_including(
                  'ancestors' => { 'nodes' => match_array(
                    [
                      hash_including('id' => ancestor.to_gid.to_s)
                    ]
                  ) }
                )
              }
            )
          end

          context 'when user does not have access' do
            it 'does not return anything' do
              post_graphql(query, current_user: guest)

              expect(work_item_data).to be_nil
            end
          end
        end

        context 'when not signed in' do
          let(:current_user) { nil }
          let(:work_item_fields) do
            <<~GRAPHQL
              features {
                hierarchy {
                  ancestors {
                    nodes {
                      id
                    }
                  }
                }
              }
            GRAPHQL
          end

          context 'when project is private' do
            before do
              project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
            end

            it 'does not list any ancestors' do
              post_graphql(query, current_user: current_user)

              expect(work_item_data).to be_nil
            end
          end

          context 'when project is public' do
            before_all do
              project.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
            end

            context 'when partial ancestors are accessible' do
              it 'truncates ancestors up to the last visible one' do
                post_graphql(query, current_user: current_user)

                expect(work_item_data).to include(
                  'features' => {
                    'hierarchy' => {
                      'ancestors' => { 'nodes' => match_array(
                        [
                          hash_including('id' => ancestor2.to_gid.to_s),
                          hash_including('id' => ancestor1.to_gid.to_s),
                          hash_including('id' => parent_epic.to_gid.to_s)
                        ]
                      ) }
                    }
                  }
                )
              end
            end

            context 'when all ancestors are accessible' do
              before do
                other_group.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
              end

              it 'shows all ancestors' do
                post_graphql(query, current_user: current_user)

                expect(work_item_data).to include(
                  'features' => {
                    'hierarchy' => {
                      'ancestors' => { 'nodes' => match_array(
                        [
                          hash_including('id' => ancestor3.to_gid.to_s),
                          hash_including('id' => private_ancestor.to_gid.to_s),
                          hash_including('id' => ancestor2.to_gid.to_s),
                          hash_including('id' => ancestor1.to_gid.to_s),
                          hash_including('id' => parent_epic.to_gid.to_s)
                        ]
                      ) }
                    }
                  }
                )
              end
            end
          end
        end
      end

      describe 'color widget' do
        let_it_be(:color) { create(:color, work_item: epic) }
        let_it_be(:global_id) { epic.to_gid.to_s }

        let(:work_item_fields) do
          <<~GRAPHQL
            id,
            features {
              color {
                color
                textColor
              }
            }
          GRAPHQL
        end

        context 'when work item epics available' do
          before do
            stub_licensed_features(epics: true, epic_colors: true)
          end

          it 'returns widget information' do
            post_graphql(query, current_user: current_user)

            expect(epic&.work_item_type&.base_type).to match('epic')
            expect(work_item_data).to include(
              'features' => {
                'color' => {
                  'color' => epic.color&.color&.to_s,
                  'textColor' => epic.color&.text_color&.to_s
                }
              }
            )
          end

          it 'avoids N+1 queries', :use_sql_query_cache do
            post_graphql(query, current_user: current_user) # warmup
            control_count = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: current_user)
            end

            create_list(:work_item, 3, namespace: group) do |item|
              create(:color, work_item: item)
            end

            expect do
              post_graphql(query, current_user: current_user)
            end.to issue_same_number_of_queries_as(control_count)
            expect_graphql_errors_to_be_empty
          end
        end

        context 'when work item epics is unavailable' do
          it 'returns without color' do
            post_graphql(query, current_user: current_user)

            expect(epic&.work_item_type&.base_type).to match('epic')
            expect(work_item_data['features']['color']).to be_nil
          end
        end
      end

      describe 'dates rolledup widget' do
        let(:global_id) { epic.to_gid.to_s }

        context 'with fixed dates' do
          let(:work_item_fields) do
            <<~GRAPHQL
              id
              workItemType {
                id
                name
              }
              features {
                startAndDueDate {
                  isFixed
                  rollUp
                  dueDate
                  dueDateSourcingMilestone { id }
                  dueDateSourcingWorkItem { id }
                  startDate
                  startDateSourcingMilestone { id }
                  startDateSourcingWorkItem { id }
                }
              }
            GRAPHQL
          end

          before do
            create(
              :work_items_dates_source,
              work_item: epic,
              due_date: due_date,
              due_date_sourcing_milestone: nil,
              start_date: start_date,
              start_date_sourcing_milestone: nil)
          end

          it 'returns widget information' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'id' => epic.to_global_id.to_s,
              'features' => {
                'startAndDueDate' => {
                  'rollUp' => true,
                  'isFixed' => false,
                  'dueDate' => due_date.to_date.to_s,
                  'dueDateSourcingMilestone' => nil,
                  'dueDateSourcingWorkItem' => nil,
                  'startDate' => start_date.to_date.to_s,
                  'startDateSourcingMilestone' => nil,
                  'startDateSourcingWorkItem' => nil
                }
              }
            )
          end
        end

        context 'with dates from child' do
          let_it_be(:child_work_item) { create(:work_item, :issue, namespace: group, author: developer) }

          let(:work_item_fields) do
            <<~GRAPHQL
              id
              workItemType {
                id
                name
              }
              features {
                startAndDueDate {
                  rollUp
                  isFixed
                  dueDate
                  dueDateSourcingMilestone { id }
                  dueDateSourcingWorkItem { id }
                  startDate
                  startDateSourcingMilestone { id }
                  startDateSourcingWorkItem { id }
                }
              }
            GRAPHQL
          end

          before do
            create(
              :work_items_dates_source,
              work_item: epic,
              due_date: due_date,
              due_date_sourcing_work_item: child_work_item,
              start_date: start_date,
              start_date_sourcing_work_item: child_work_item)
          end

          it 'returns widget information' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'id' => epic.to_global_id.to_s,
              'features' => {
                'startAndDueDate' => {
                  'rollUp' => true,
                  'isFixed' => false,
                  'dueDate' => due_date.to_date.to_s,
                  'dueDateSourcingMilestone' => nil,
                  'dueDateSourcingWorkItem' => {
                    'id' => child_work_item.to_global_id.to_s
                  },
                  'startDate' => start_date.to_date.to_s,
                  'startDateSourcingMilestone' => nil,
                  'startDateSourcingWorkItem' => {
                    'id' => child_work_item.to_global_id.to_s
                  }
                }
              }
            )
          end
        end

        context 'with dates from milestone' do
          let(:work_item_fields) do
            <<~GRAPHQL
              id
              workItemType {
                id
                name
              }
              features {
                startAndDueDate {
                  rollUp
                  isFixed
                  dueDate
                  dueDateSourcingMilestone { id }
                  dueDateSourcingWorkItem { id }
                  startDate
                  startDateSourcingMilestone { id }
                  startDateSourcingWorkItem { id }
                }
              }
            GRAPHQL
          end

          before do
            create(
              :work_items_dates_source,
              work_item: epic,
              due_date: due_date,
              due_date_sourcing_milestone: milestone,
              start_date: start_date,
              start_date_sourcing_milestone: milestone)
          end

          it 'returns widget information' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'id' => epic.to_global_id.to_s,
              'features' => {
                'startAndDueDate' => {
                  'rollUp' => true,
                  'isFixed' => false,
                  'dueDate' => due_date.to_date.to_s,
                  'dueDateSourcingMilestone' => {
                    'id' => milestone.to_global_id.to_s
                  },
                  'dueDateSourcingWorkItem' => nil,
                  'startDate' => start_date.to_date.to_s,
                  'startDateSourcingMilestone' => {
                    'id' => milestone.to_global_id.to_s
                  },
                  'startDateSourcingWorkItem' => nil
                }
              }
            )
          end
        end
      end

      describe 'development widget' do
        context 'when fetching related feature flags' do
          let_it_be(:feature_flags) { create_list(:operations_feature_flag, 4, project: project) }
          let(:work_item_fields) do
            <<~GRAPHQL
              id
              features {
                development {
                  featureFlags {
                    nodes {
                      id
                      name
                    }
                  }
                }
              }
            GRAPHQL
          end

          before_all do
            feature_flags.each { |ff| create(:feature_flag_issue, issue_id: work_item.id, feature_flag: ff) }
          end

          before do
            post_graphql(query, current_user: current_user)
          end

          context 'when user is developer' do
            let(:current_user) { developer }

            it 'returns related feature flags in the response' do
              expect(work_item_data['features']['development']).to match(
                'featureFlags' => {
                  'nodes' => match_array(
                    feature_flags.map { |ff| hash_including('id' => ff.to_gid.to_s, 'name' => ff.name) }
                  )
                }
              )
            end

            it 'avoids N + 1 queries', :use_sql_query_cache do
              # warm-up already don in the before block
              control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
                post_graphql(query, current_user: current_user)
              end

              2.times do
                create(
                  :feature_flag_issue,
                  issue_id: work_item.id,
                  feature_flag: create(:operations_feature_flag, project: project)
                )
              end

              expect do
                post_graphql(query, current_user: current_user)
              end.to issue_same_number_of_queries_as(control)
            end
          end

          context 'when user is guest' do
            let(:current_user) { guest }

            it 'returns an empty list of feature flags' do
              expect(work_item_data['features']['development']).to eq(
                'featureFlags' => {
                  'nodes' => []
                }
              )
            end
          end

          # Read through `widgets`: `WorkItemFeatures` has no granular directive yet.
          context 'when a granular token reads the feature flags' do
            let(:current_user) { developer }
            let(:work_item_fields) do
              <<~GRAPHQL
                widgets(onlyTypes: [DEVELOPMENT]) {
                  ... on WorkItemWidgetDevelopment { featureFlags { nodes { name } } }
                }
              GRAPHQL
            end

            let(:user) { developer }
            let(:boundary_object) { project }
            let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

            it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_work_item do
              let(:parent_data_path) { [:work_item, :widgets, 0] }
              let(:field_data_path) { [:work_item, :widgets, 0, :feature_flags, :nodes, 0] }
            end

            context 'when the token can read the feature flags of the project' do
              let(:pat) do
                create(:granular_pat, user: developer, boundary: ::Authz::Boundary.for(project),
                  permissions: %w[read_work_item read_feature_flag])
              end

              it 'returns the feature flags', :aggregate_failures do
                request

                expect(graphql_errors).to be_nil
                expect(graphql_data_at(:work_item, :widgets, 0, :feature_flags, :nodes, :name))
                  .to match_array(feature_flags.map(&:name))
              end
            end
          end
        end
      end

      shared_examples 'avoids N+1 queries for processing participants' do
        include_context 'when user tracking is disabled'

        specify do
          users = create_list(:user, 6)

          # Add 3 participant to the legacy epic
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: work_item, user: users[0])
          note = create(:note, noteable: work_item.synced_epic, author: users[1], project: project)
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: note, user: users[2])

          post_graphql(query, current_user: current_user) # warm-up

          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, current_user: current_user)
          end

          # Add 3 more participants to the legacy epic
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: work_item.synced_epic, user: users[3])
          note = create(:note, noteable: work_item.synced_epic, author: users[4], project: project)
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: note, user: users[5])

          expect do
            post_graphql(query, current_user: current_user)
          end.not_to exceed_all_query_limit(control)
        end
      end

      describe 'notifications widget' do
        let_it_be(:work_item) do
          create(:work_item, :epic_with_legacy_epic, :group_level, namespace: group, author: developer)
        end

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              notifications {
                subscribed
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(epics: true)
        end

        it 'returns widget information' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data).to include(
            'id' => work_item.to_gid.to_s,
            'features' => {
              'notifications' => {
                'subscribed' => work_item.subscribed?(current_user, project)
              }
            }
          )
        end

        it_behaves_like 'avoids N+1 queries for processing participants'
      end

      describe 'participants widget' do
        let_it_be(:work_item) do
          create(:work_item, :epic_with_legacy_epic, :group_level, namespace: group, author: developer)
        end

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              participants {
                participants {
                  nodes {
                    id
                  }
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(epics: true)
        end

        it 'returns participants' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data).to include(
            'id' => work_item.to_gid.to_s,
            'features' => {
              'participants' => {
                'participants' => { 'nodes' => [{ "id" => "gid://gitlab/User/#{work_item.author.id}" }] }
              }
            }
          )
        end

        context 'with quarantine', quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/480907' do
          it_behaves_like 'avoids N+1 queries for processing participants'
        end
      end

      describe 'custom fields widget' do
        include_context 'with group configured with custom fields'

        let_it_be(:project) { create(:project, group: group, creator: developer) }
        let_it_be(:work_item) { create(:work_item, work_item_type: issue_type, project: project) }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              customFields {
                customFieldValues {
                  customField {
                    id
                  }
                  ... on WorkItemTextFieldValue {
                    value
                  }
                  ... on WorkItemNumberFieldValue {
                    value
                  }
                  ... on WorkItemDateFieldValue {
                    value
                  }
                  ... on WorkItemSelectFieldValue {
                    selectedOptions {
                      id
                    }
                  }
                }
              }
            }
          GRAPHQL
        end

        before_all do
          group.add_guest(guest)

          create(:work_item_text_field_value, work_item: work_item, custom_field: text_field, value: 'text value')
          create(:work_item_number_field_value, work_item: work_item, custom_field: number_field, value: 10)

          create(:work_item_select_field_value, work_item: work_item, custom_field: select_field,
            custom_field_select_option: select_option_2)

          create(:work_item_select_field_value, work_item: work_item, custom_field: multi_select_field,
            custom_field_select_option: multi_select_option_3)
          create(:work_item_select_field_value, work_item: work_item, custom_field: multi_select_field,
            custom_field_select_option: multi_select_option_1)
        end

        before do
          stub_licensed_features(custom_fields: true)
        end

        it 'returns widget information' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data).to include(
            'id' => work_item.to_gid.to_s,
            'features' => {
              'customFields' => {
                'customFieldValues' => [
                  {
                    'customField' => { 'id' => select_field.to_gid.to_s },
                    'selectedOptions' => [
                      { 'id' => select_option_2.to_gid.to_s }
                    ]
                  },
                  {
                    'customField' => { 'id' => number_field.to_gid.to_s },
                    'value' => 10
                  },
                  {
                    'customField' => { 'id' => date_field.to_gid.to_s },
                    'value' => nil
                  },
                  {
                    'customField' => { 'id' => text_field.to_gid.to_s },
                    'value' => 'text value'
                  },
                  {
                    'customField' => { 'id' => multi_select_field.to_gid.to_s },
                    'selectedOptions' => [
                      { 'id' => multi_select_option_1.to_gid.to_s },
                      { 'id' => multi_select_option_3.to_gid.to_s }
                    ]
                  }
                ]
              }
            }
          )
        end

        context 'when only some custom field values are requested' do
          let(:work_item_fields) do
            <<~GRAPHQL
              id
              features {
                customFields {
                  customFieldValues(customFieldIds: ["#{text_field.to_gid}", "#{number_field.to_gid}"]) {
                    customField {
                      id
                    }
                    ... on WorkItemTextFieldValue {
                      value
                    }
                    ... on WorkItemNumberFieldValue {
                      value
                    }
                    ... on WorkItemSelectFieldValue {
                      selectedOptions {
                        id
                      }
                    }
                  }
                }
              }
            GRAPHQL
          end

          it 'only returns requested custom field values' do
            post_graphql(query, current_user: current_user)

            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'customFields' => {
                  'customFieldValues' => [
                    {
                      'customField' => { 'id' => number_field.to_gid.to_s },
                      'value' => 10
                    },
                    {
                      'customField' => { 'id' => text_field.to_gid.to_s },
                      'value' => 'text value'
                    }
                  ]
                }
              }
            )
          end
        end

        context 'when a granular token reads the custom field values' do
          let(:work_item_fields) do
            <<~GRAPHQL
              widgets(onlyTypes: [CUSTOM_FIELDS]) {
                ... on WorkItemWidgetCustomFields {
                  customFieldValues {
                    customField { id name }
                    ... on WorkItemTextFieldValue { value }
                    ... on WorkItemNumberFieldValue { value }
                    ... on WorkItemDateFieldValue { value }
                    ... on WorkItemSelectFieldValue { selectedOptions { id value } }
                  }
                }
              }
            GRAPHQL
          end

          let(:user) { guest }
          let(:boundary_object) { project }
          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            :read_work_item do
            let(:skipped_data_path) { [:work_item, :widgets, 0, :custom_field_values, :custom_field, :id] }
          end

          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            :read_work_item do
            let(:skipped_data_path) { [:work_item, :widgets, 0, :custom_field_values, :selected_options, :id] }
          end
        end
      end

      describe 'ai session widget' do
        let_it_be(:duo_workflow) do
          create(:duo_workflows_workflow, project: project, user: developer, issue: work_item)
        end

        let_it_be(:chat_workflow) do
          create(:duo_workflows_workflow, :agentic_chat, project: project, user: developer, issue: work_item)
        end

        let(:current_user) { developer }

        let(:work_item_fields) do
          <<~GRAPHQL
            id
            features {
              aiSession {
                duoWorkflows {
                  nodes {
                    id
                    status
                    statusGroup
                  }
                }
              }
            }
          GRAPHQL
        end

        context 'when ai_workflows feature is licensed' do
          before do
            stub_licensed_features(ai_workflows: true)
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
            allow_any_instance_of(User).to receive(:allowed_to_use).and_return( # rubocop:disable RSpec/AnyInstanceOf -- not the next instance
              Ai::UserAuthorizable::Response.new(allowed?: true, namespace_ids: [group.id])
            )

            post_graphql(query, current_user: current_user)
          end

          it 'returns widget information without chat sessions', :aggregate_failures do
            expect(work_item_data).to include(
              'id' => work_item.to_gid.to_s,
              'features' => {
                'aiSession' => {
                  'duoWorkflows' => {
                    'nodes' => [
                      {
                        'id' => duo_workflow.to_gid.to_s,
                        'status' => 'CREATED',
                        'statusGroup' => 'ACTIVE'
                      }
                    ]
                  }
                }
              }
            )

            ids = work_item_data.dig('features', 'aiSession', 'duoWorkflows', 'nodes').pluck('id')

            expect(ids).not_to include(chat_workflow.to_gid.to_s)
          end

          describe 'build fields' do
            let_it_be(:developer_session) do
              create(:duo_workflows_workflow, :finished, project: project, user: developer, issue: work_item,
                workflow_definition: ::Ai::Catalog::FoundationalFlow.developer_v1.reference)
            end

            let_it_be(:merge_request) { create(:merge_request, source_project: project) }

            let(:work_item_fields) do
              <<~GRAPHQL
                features {
                  aiSession {
                    buildState
                    buildSession { id }
                    buildMergeRequests { id webPath }
                  }
                }
              GRAPHQL
            end

            let(:ai_session) { work_item_data.dig('features', 'aiSession') }

            before_all do
              create(:duo_workflows_workflow_merge_request, workflow: developer_session, merge_request: merge_request,
                link_type: :created)
            end

            it 'returns the build state, session and merge requests' do
              expect(ai_session).to eq(
                'buildState' => 'READY_FOR_REVIEW',
                'buildSession' => { 'id' => developer_session.to_gid.to_s },
                'buildMergeRequests' => [{
                  'id' => merge_request.to_gid.to_s,
                  'webPath' => Gitlab::Routing.url_helpers.project_merge_request_path(project, merge_request)
                }]
              )
            end

            context 'when the user cannot read the session' do
              let(:current_user) { guest }

              it 'returns no build' do
                expect(ai_session).to eq(
                  'buildState' => nil,
                  'buildSession' => nil,
                  'buildMergeRequests' => []
                )
              end
            end

            it 'can only be resolved for one work item in a request' do
              list_query = graphql_query_for(:project, { full_path: project.full_path },
                query_graphql_field(:work_items, {}, "nodes { #{work_item_fields} }"))
              create(:work_item, project: project)

              post_graphql(list_query, current_user: current_user)

              expect(graphql_errors).to include(a_hash_including('message' => a_string_including('buildState')))
            end
          end

          describe 'canReadDuoWorkflows' do
            let(:work_item_fields) do
              <<~GRAPHQL
                features {
                  aiSession {
                    canReadDuoWorkflows
                  }
                }
              GRAPHQL
            end

            let(:can_read) { work_item_data.dig('features', 'aiSession', 'canReadDuoWorkflows') }

            it 'is true for a user who can use flows in the project' do
              expect(can_read).to be(true)
            end

            context 'when the user cannot read any session' do
              let(:current_user) { guest }

              it { expect(can_read).to be(false) }
            end

            context 'when the user started a session but cannot use flows or agentic chat in the project' do
              let_it_be(:invoker) { create(:user, guest_of: project) }

              let(:current_user) { invoker }

              before_all do
                create(:duo_workflows_workflow, project: project, user: invoker, issue: work_item)
              end

              it { expect(can_read).to be(false) }
            end

            context 'when the user can use agentic chat but cannot use flows in the project' do
              let(:current_user) { guest }

              before do
                allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :agentic_chat).and_return(true)

                post_graphql(query, current_user: current_user)
              end

              it { expect(can_read).to be(true) }
            end

            context 'when the work item belongs to a group' do
              let(:global_id) { group_work_item.to_gid.to_s }

              before do
                stub_licensed_features(ai_workflows: true, epics: true)
                allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)

                post_graphql(query, current_user: current_user)
              end

              it 'is true for a user who can use flows in the group' do
                expect(can_read).to be(true)
              end
            end

            context 'when the user is signed out' do
              let(:current_user) { nil }

              before do
                group.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
                project.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)

                post_graphql(query, current_user: current_user)
              end

              it { expect(can_read).to be(false) }
            end

            it 'adds no queries per work item in a list' do
              list_query = graphql_query_for(:project, { full_path: project.full_path },
                query_graphql_field(:work_items, {}, "nodes { #{work_item_fields} }"))

              post_graphql(list_query, current_user: guest)
              control = ActiveRecord::QueryRecorder.new { post_graphql(list_query, current_user: guest) }
              control_size = graphql_data_at(:project, :work_items, :nodes).size

              create_list(:work_item, 3, project: project)

              expect { post_graphql(list_query, current_user: guest) }.not_to exceed_query_limit(control)
              expect(graphql_data_at(:project, :work_items, :nodes).size).to eq(control_size + 3)
            end

            context 'when a list spans several projects' do
              def reference_query(items, widget_field)
                refs = items.map { |item| "#{item.project.full_path}##{item.iid}" }

                <<~GRAPHQL
                  query {
                    workItemsByReference(contextNamespacePath: "#{group.full_path}", refs: #{refs.to_json}) {
                      nodes { id features { aiSession { #{widget_field} } } }
                    }
                  }
                GRAPHQL
              end

              def field_query_count(items)
                without = ActiveRecord::QueryRecorder.new do
                  post_graphql(reference_query(items, 'type'), current_user: guest)
                end
                with = ActiveRecord::QueryRecorder.new do
                  post_graphql(reference_query(items, 'canReadDuoWorkflows'), current_user: guest)
                end

                with.count - without.count
              end

              def work_item_in_new_project
                create(:work_item, project: create(:project, group: group))
              end

              # The parent abilities are cached per project, but each project loads its
              # project_settings once for duo_features_enabled.
              it 'adds one query per extra project' do
                items = Array.new(2) { work_item_in_new_project }
                post_graphql(reference_query(items, 'canReadDuoWorkflows'), current_user: guest)
                control = field_query_count(items)

                items << work_item_in_new_project

                expect(field_query_count(items)).to eq(control + 1)
                expect(graphql_data_at(:work_items_by_reference, :nodes).size).to eq(3)
              end
            end

            context 'when the user can read agent artifacts but cannot use flows in the project' do
              let_it_be(:reviewer) { create(:user) }
              let_it_be(:reviewer_role) { create(:member_role, :guest, :read_agent_artifacts, namespace: group) }

              let(:current_user) { reviewer }

              before_all do
                create(:project_member, :guest, member_role: reviewer_role, user: reviewer, project: project)
              end

              before do
                stub_licensed_features(ai_workflows: true, custom_roles: true, project_level_compliance_dashboard: true)

                post_graphql(query, current_user: current_user)
              end

              it { expect(can_read).to be(true) }
            end
          end

          context 'when the sessions select per-session fields' do
            let(:work_item_fields) do
              <<~GRAPHQL
                features {
                  aiSession {
                    duoWorkflows {
                      nodes {
                        id
                        agentName
                        userPermissions {
                          restartDuoWorkflow
                        }
                        user {
                          id
                          username
                        }
                        project {
                          id
                          fullPath
                        }
                      }
                    }
                  }
                }
              GRAPHQL
            end

            # skip_cached: false, because a per-session project load repeats identical SQL and would
            # otherwise be hidden by the query cache.
            it 'avoids N+1 queries as more sessions are linked', :request_store, :use_sql_query_cache do
              post_graphql(query, current_user: current_user)
              control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
                post_graphql(query, current_user: current_user)
              end

              create_list(:duo_workflows_workflow, 2, :failed, project: project, user: developer, issue: work_item)

              expect do
                post_graphql(query, current_user: current_user)
              end.not_to exceed_all_query_limit(control)
            end
          end
        end

        context 'when ai_workflows feature is unlicensed' do
          before do
            stub_licensed_features(ai_workflows: false)

            post_graphql(query, current_user: current_user)
          end

          it 'returns without ai session' do
            expect(work_item_data['features']['aiSession']).to be_nil
          end
        end
      end
    end

    context 'when querying work item type information' do
      include_context 'with work item types request context EE'

      let(:work_item_fields) { "workItemType { #{work_item_type_fields} }" }

      context 'when work item exists at the project level' do
        it 'returns work item type information' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data['workItemType']).to match(
            expected_work_item_type_response(work_item.resource_parent, current_user, work_item.work_item_type).first
          )
        end
      end

      context 'when work item exists at the group level' do
        let(:work_item) { group_work_item }

        it 'returns work item type information' do
          post_graphql(query, current_user: current_user)

          expect(work_item_data['workItemType']).to match(
            expected_work_item_type_response(work_item.resource_parent, current_user, work_item.work_item_type).first
          )
        end
      end
    end

    context 'when accessing sync epic work item' do
      let_it_be(:epic) { create(:epic, :with_synced_work_item, group: group, author: developer) }
      let(:work_item) { epic.work_item }
      let(:work_item_fields) { "id title" }

      it 'can access sync epic work item' do
        post_graphql(query, current_user: current_user)

        expect(work_item_data['id']).to eq(work_item.to_gid.to_s)
        expect(work_item_data['title']).to eq(work_item.title)
      end
    end

    describe 'vulnerabilities widget' do
      let_it_be(:vulnerability) { create(:vulnerability, project: project, author: developer) }
      let_it_be(:vulnerable_work_item) do
        create(:work_item, project: project).tap do |item|
          create(:vulnerabilities_issue_link, issue: item, vulnerability: vulnerability)
        end
      end

      before do
        stub_licensed_features(security_dashboard: true)
      end

      # The token must authorize the WorkItem type (`read_work_item`) and the
      # CountableVulnerability type resolved through the vulnerabilities widget
      # (`read_vulnerability`).
      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_work_item, :read_vulnerability] do
        let(:user) { developer }
        let(:boundary_object) { project }
        let(:global_id) { vulnerable_work_item.to_gid.to_s }
        let(:work_item_fields) do
          <<~GRAPHQL
            id
            widgets {
              ... on WorkItemWidgetVulnerabilities {
                relatedVulnerabilities {
                  nodes { id }
                }
              }
            }
          GRAPHQL
        end

        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_work_item, :read_vulnerability] do
        let(:user) { developer }
        let(:boundary_object) { project }
        let(:global_id) { vulnerable_work_item.to_gid.to_s }
        let(:work_item_fields) do
          <<~GRAPHQL
            widgets {
              ... on WorkItemWidgetVulnerabilities {
                relatedVulnerabilities {
                  nodes { userPermissions { readVulnerability } }
                }
              }
            }
          GRAPHQL
        end

        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
        let(:skipped_data_path) { %i[work_item widgets related_vulnerabilities nodes user_permissions] }
      end

      context 'when querying the child types that only hold data of the vulnerability' do
        using RSpec::Parameterized::TableSyntax

        let_it_be(:vulnerability_with_finding) do
          create(:vulnerability, :with_finding, project: project, author: developer)
        end

        let_it_be(:work_item_with_finding) do
          create(:work_item, project: project).tap do |item|
            create(:vulnerabilities_issue_link, issue: item, vulnerability: vulnerability_with_finding)
          end
        end

        before_all do
          finding = vulnerability_with_finding.vulnerability_finding
          create(:vulnerabilities_flag, finding: finding)
          create(:vulnerability_state_transition, vulnerability: vulnerability_with_finding)
          create(:vulnerability_representation_information, vulnerability: vulnerability_with_finding)
          create(:vulnerability_triggered_workflow, vulnerability_occurrence: finding,
            workflow: create(:duo_workflows_workflow, project: project, user: developer))
        end

        where(:vulnerability_fields, :child_path) do
          'archivalInformation { aboutToBeArchived }'         | %i[archival_information]
          'flags { nodes { id } }'                            | %i[flags nodes id]
          'latestFlag { id }'                                 | %i[latest_flag id]
          'representationInformation { resolvedInCommitSha }' | %i[representation_information resolved_in_commit_sha]
          'stateTransitions { nodes { id } }'                 | %i[state_transitions nodes id]
          'aiWorkflows { nodes { workflowName } }'            | %i[ai_workflows nodes workflow_name]
        end

        with_them do
          it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
            [:read_work_item, :read_vulnerability] do
            let(:user) { developer }
            let(:boundary_object) { project }
            let(:global_id) { work_item_with_finding.to_gid.to_s }
            let(:work_item_fields) do
              <<~GRAPHQL
                widgets {
                  ... on WorkItemWidgetVulnerabilities {
                    relatedVulnerabilities { nodes { #{vulnerability_fields} } }
                  }
                }
              GRAPHQL
            end

            let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
            let(:skipped_data_path) { %i[work_item widgets related_vulnerabilities nodes] + child_path }
          end
        end
      end
    end

    describe 'status widget (WorkItemStatus child type)' do
      let_it_be(:work_item_with_status) { create(:work_item, :task, project: project) }
      let_it_be(:current_status) do
        create(:work_item_current_status, :system_defined, work_item: work_item_with_status)
      end

      before do
        stub_licensed_features(work_item_status: true)
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:user) { developer }
        let(:boundary_object) { project }
        let(:global_id) { work_item_with_status.to_gid.to_s }
        let(:work_item_fields) do
          <<~GRAPHQL
            features {
              status {
                status { id name }
              }
            }
          GRAPHQL
        end

        let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
        let(:skipped_data_path) { %i[work_item features status status] }
      end
    end
  end

  context 'with array field limit validation' do
    let(:limit) { WorkItems::SharedFilterArguments::MAX_FIELD_LIMIT }
    let(:too_many_values) { (1..(limit + 1)).map { |i| "value#{i}" } }
    let(:query) do
      %(
        query {
          group(fullPath: "#{group.full_path}") {
            workItems#{field_args} {
              edges {
                node {
                  title
                  id
                }
              }
            }
          }
        }
      )
    end

    shared_examples 'validates field limit' do
      it 'throws an error when filtering by too many items' do
        result = GitlabSchema.execute(query, context: { current_user: current_user })

        expect(result['errors']).to be_present
        expect(result['errors'].first['message']).to eq("#{field_name} is too long (maximum is #{limit})")
      end
    end

    context 'when using direct filters' do
      let(:field_args) { "(first: 10, #{field_name}: #{too_many_values})" }

      context "when filtering by milestone_title" do
        let(:field_name) { 'milestoneTitle' }

        include_examples 'validates field limit'
      end

      context "when filtering by assignee_usernames" do
        let(:field_name) { 'assigneeUsernames' }

        include_examples 'validates field limit'
      end

      context "when filtering by iids" do
        let(:field_name) { 'iids' }
        let(:too_many_values) { (1..(limit + 1)).map(&:to_s) }

        include_examples 'validates field limit'
      end

      context "when filtering by parent_ids" do
        let(:field_name) { 'parentIds' }
        let(:too_many_values) { (1..(limit + 1)).map { |i| "gid://gitlab/WorkItem/#{i}" } }

        include_examples 'validates field limit'
      end

      context "when filtering by release_tag" do
        let(:field_name) { 'releaseTag' }

        include_examples 'validates field limit'
      end

      context "when filtering by iteration_id" do
        let(:field_name) { 'iterationId' }
        let(:too_many_values) { (1..(limit + 1)).map { |i| "gid://gitlab/Iteration/#{i}" } }

        include_examples 'validates field limit'
      end

      context "when filtering by iteration_cadence_id" do
        let(:field_name) { 'iterationCadenceId' }
        let(:too_many_values) { (1..(limit + 1)).map { |i| "gid://gitlab/Iterations::Cadence/#{i}" } }

        include_examples 'validates field limit'
      end

      context "when filtering by label_name" do
        let(:field_name) { 'labelName' }

        include_examples 'validates field limit'
      end

      context "when filtering by custom_field" do
        let(:field_name) { 'customField' }
        let(:too_many_values) do
          items = (1..(limit + 1)).map do |i|
            gid = "gid://gitlab/Issuables::CustomFieldSelectOption/#{i}"

            "{selectedOptionIds: \"#{gid}\", customFieldName: \"Name #{i}\"}"
          end

          "[#{items.join(', ')}]"
        end

        include_examples 'validates field limit'
      end

      context "when filtering by selectedOptionIds in custom_field" do
        let(:field_name) { 'selectedOptionIds' }
        let(:too_many_values) do
          option_ids = (1..(limit + 1)).map do |i|
            "\"gid://gitlab/Issuables::CustomFieldSelectOption/#{i}\""
          end

          "[{customFieldName: \"Name\", selectedOptionIds: [#{option_ids.join(', ')}]}]"
        end

        let(:field_args) { "(first: 10, customField: #{too_many_values})" }

        include_examples 'validates field limit'
      end

      context "when filtering by selectedOptionValues in custom_field" do
        let(:field_name) { 'selectedOptionValues' }
        let(:too_many_values) do
          option_values = (1..(limit + 1)).map do |i|
            "\"Value #{i}\""
          end

          "[{customFieldName: \"Name\", selectedOptionValues: [#{option_values.join(', ')}]}]"
        end

        let(:field_args) { "(first: 10, customField: #{too_many_values})" }

        include_examples 'validates field limit'
      end
    end

    context 'when using OR filters' do
      let(:field_args) { "(first: 10, or: { #{field_name}: #{too_many_values} })" }

      context "when filtering by OR assignee_usernames" do
        let(:field_name) { 'assigneeUsernames' }

        include_examples 'validates field limit'
      end

      context "when filtering by OR author_usernames" do
        let(:field_name) { 'authorUsernames' }

        include_examples 'validates field limit'
      end

      context "when filtering by OR label_names" do
        let(:field_name) { 'labelNames' }

        include_examples 'validates field limit'
      end
    end

    context 'when using NOT filters' do
      let(:field_args) { "(first: 10, not: { #{field_name}: #{too_many_values} })" }

      context "when filtering by NOT assignee_usernames" do
        let(:field_name) { 'assigneeUsernames' }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT author_username" do
        let(:field_name) { 'authorUsername' }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT label_name" do
        let(:field_name) { 'labelName' }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT milestone_title" do
        let(:field_name) { 'milestoneTitle' }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT release_tag" do
        let(:field_name) { 'releaseTag' }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT iteration_id" do
        let(:field_name) { 'iterationId' }
        let(:too_many_values) { (1..(limit + 1)).map { |i| "gid://gitlab/Iteration/#{i}" } }

        include_examples 'validates field limit'
      end

      context "when filtering by NOT parent_ids" do
        let(:field_name) { 'parentIds' }
        let(:too_many_values) { (1..(limit + 1)).map { |i| "gid://gitlab/WorkItem/#{i}" } }

        include_examples 'validates field limit'
      end
    end
  end
end
