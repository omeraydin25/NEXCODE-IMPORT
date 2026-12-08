# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting a work item list for a group', feature_category: :team_planning do
  include_context 'with work items list request'

  let_it_be_with_reload(:user_pats) do
    { user => create(:personal_access_token, user: user), reporter => create(:personal_access_token, user: reporter) }
  end

  let(:work_items_data) { graphql_data['group']['workItems']['nodes'] }
  let(:query_full_path) { group.full_path }

  describe 'N + 1 queries' do
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:label1) { create(:group_label, group: group) }
    let_it_be(:label2) { create(:group_label, group: group) }
    let_it_be(:milestone1) { create(:milestone, group: group) }
    let_it_be(:milestone2) { create(:milestone, group: group) }

    let_it_be(:project_work_item) { create(:work_item, project: project) }
    let_it_be(:sub_group_work_item) do
      create(
        :work_item,
        namespace: sub_group,
        author: reporter,
        milestone: milestone1,
        labels: [label1]
      ) do |work_item|
        create(:award_emoji, name: 'star', awardable: work_item)
      end
    end

    let_it_be(:group_work_item) do
      create(
        :work_item,
        :epic_with_legacy_epic,
        namespace: group,
        author: reporter,
        title: 'search_term',
        milestone: milestone2,
        labels: [label2]
      ) do |work_item|
        create(:award_emoji, name: 'star', awardable: work_item)
        create(:award_emoji, name: 'rocket', awardable: work_item.sync_object)
      end
    end

    let_it_be(:confidential_work_item) do
      create(:work_item, :confidential, namespace: group, author: reporter)
    end

    let_it_be(:other_work_item) do
      create(:work_item, project: create(:project, creator: project.creator))
    end

    shared_examples 'work items resolver without N + 1 queries' do
      it 'avoids N+1 queries', :use_sql_query_cache do
        post_graphql(query, current_user: current_user) # Warmup

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(query, current_user: current_user)
        end

        expect_graphql_errors_to_be_empty

        create_list(
          :work_item,
          3,
          :epic_with_legacy_epic,
          namespace: group,
          labels: [label1, label2],
          milestone: milestone2,
          author: reporter
        ) do |work_item|
          create(:award_emoji, name: 'eyes', awardable: work_item)
          create(:award_emoji, name: 'rocket', awardable: work_item.sync_object)
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: work_item.sync_object)
        end

        expect do
          post_graphql(query, current_user: current_user)
        end.not_to exceed_all_query_limit(control)
        expect_graphql_errors_to_be_empty
      end
    end

    context 'when querying root fields' do
      it_behaves_like 'work items resolver without N + 1 queries'
    end

    context 'when querying work items in different subgroups' do
      let(:item_filter_params) { { include_descendants: true } }
      let(:request_user) { current_user }

      def create_work_item_in_new_subgroup
        subgroup = create(:group, :public, parent: create(:group, :public, parent: group))
        create(:work_item, :issue, project: create(:project, :public, group: subgroup, creator: project.creator))
      end

      shared_examples 'a work items list that adds no query for more subgroups' do
        it 'adds no query for more subgroups', :request_store, :use_sql_query_cache, :clean_gitlab_redis_shared_state do
          create_work_item_in_new_subgroup
          post_graphql(query, current_user: request_user)

          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, current_user: request_user)
          end

          2.times { create_work_item_in_new_subgroup }

          expect do
            post_graphql(query, current_user: request_user)
          end.to issue_same_number_of_queries_as(control)
          expect_graphql_errors_to_be_empty
        end
      end

      context 'with the fields the MCP list_work_items tool selects' do
        let(:fields) { 'nodes { id webUrl reference(full: true) workItemType { id name } }' }

        it_behaves_like 'a work items list that adds no query for more subgroups'
      end

      context 'with the namespace full path' do
        let(:fields) { 'nodes { id namespace { fullPath } }' }

        it_behaves_like 'a work items list that adds no query for more subgroups'
      end

      context 'with session authentication' do
        let(:fields) { 'nodes { id workItemType { id name } }' }
        let(:request_user) { nil }

        before do
          sign_in(current_user)
        end

        it_behaves_like 'a work items list that adds no query for more subgroups'
      end

      context 'with group-level work items' do
        let(:fields) { 'nodes { id webUrl reference(full: true) workItemType { id name } }' }

        before do
          stub_licensed_features(epics: true)
        end

        def create_work_item_in_new_subgroup
          subgroup = create(:group, :public, parent: create(:group, :public, parent: group))
          create(:work_item, :epic, namespace: subgroup, author: project.creator)
        end

        it_behaves_like 'a work items list that adds no query for more subgroups'
      end

      context 'with group-level and project work items in the same subgroup' do
        let(:fields) { 'nodes { id webUrl reference(full: true) workItemType { id name } }' }

        before do
          stub_licensed_features(epics: true)
        end

        def create_work_item_in_new_subgroup
          subgroup = create(:group, :public, parent: create(:group, :public, parent: group))
          create(:work_item, :epic, namespace: subgroup, author: project.creator)
          create(:work_item, :issue, project: create(:project, :public, group: subgroup, creator: project.creator))
        end

        it_behaves_like 'a work items list that adds no query for more subgroups'
      end
    end

    # We need a separate example since all_graphql_fields_for will not fetch fields from types
    # that implement the widget interface. Only `type` for the widgets field.
    context 'when querying the widget interface' do
      before do
        stub_licensed_features(epics: true, subepics: true, work_item_status: true)
      end

      let(:fields) do
        <<~GRAPHQL
          nodes {
            widgets {
              type
              ... on WorkItemWidgetDescription {
                edited
                lastEditedAt
                lastEditedBy {
                  webPath
                  username
                }
                taskCompletionStatus {
                  completedCount
                  count
                }
              }
              ... on WorkItemWidgetAssignees {
                assignees { nodes { id } }
              }
              ... on WorkItemWidgetHierarchy {
                parent { id }
                children {
                  nodes {
                    id
                  }
                }
              }
              ... on WorkItemWidgetLabels {
                labels { nodes { id } }
                allowsScopedLabels
              }
              ... on WorkItemWidgetMilestone {
                milestone {
                  id
                }
              }
              ... on WorkItemWidgetAwardEmoji {
                upvotes
                downvotes
                awardEmoji {
                  nodes {
                    name
                  }
                }
              }
              ... on WorkItemWidgetStatus {
                status {
                  id
                  name
                  color
                  iconName
                  position
                }
              }
            }
          }
        GRAPHQL
      end

      it_behaves_like 'work items resolver without N + 1 queries'

      context 'when querying for WorkItemWidgetAwardEmoji' do
        it 'queries unified award emojis correctly' do
          post_with_user_pat(query)

          data = graphql_data_at(:group, :workItems, :nodes, 0, :widgets)
          data = data.find { |k| k if k['type'] == 'AWARD_EMOJI' }['awardEmoji']['nodes']
          expect(data.flat_map(&:values)).to match_array(%w[star rocket])
        end

        it 'fetches unified upvotes and downvotes' do
          sync_object = group_work_item.sync_object
          other_user = project.creator

          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: group_work_item, user: user)
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: sync_object, user: reporter)
          create(:award_emoji, name: AwardEmoji::THUMBS_UP, awardable: sync_object, user: other_user)
          create(:award_emoji, name: AwardEmoji::THUMBS_DOWN, awardable: sync_object, user: user)

          post_with_user_pat(query)

          data = graphql_data_at(:group, :workItems, :nodes, 0, :widgets)
          upvotes = data.find { |k| k if k['type'] == 'AWARD_EMOJI' }['upvotes']
          downvotes = data.find { |k| k if k['type'] == 'AWARD_EMOJI' }['downvotes']

          expect(upvotes).to eq(3)
          expect(downvotes).to eq(1)
        end
      end

      context 'when querying for WorkItemWidgetStatus' do
        let_it_be(:work_item_1) { create(:work_item, :task, namespace: group, author: project.creator) }
        let_it_be(:work_item_2) { create(:work_item, :task, namespace: group, author: project.creator) }
        let_it_be(:work_item_type) { build(:work_item_system_defined_type, :task) }

        let(:work_items) { graphql_data_at(:group, :workItems, :nodes) }

        RSpec.shared_examples 'checks for N+1 queries' do
          it 'avoids N+1 queries', :use_sql_query_cache do
            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: current_user)
            end

            additional_work_item_1 = create(:work_item, :task, project: project)
            additional_work_item_2 = create(:work_item, :task, project: project)

            create(:work_item_current_status, :system_defined, work_item: additional_work_item_1)
            create(:work_item_current_status, :system_defined, work_item: additional_work_item_2)

            expect do
              post_graphql(query, current_user: current_user)
            end.not_to exceed_query_limit(control).allow_skip_cache_inconsistency
          end
        end

        context 'when feature is licensed' do
          context 'with current statuses' do
            context 'with system-defined status' do
              it 'returns system-defined status data' do
                create(:work_item_current_status, :system_defined, work_item: work_item_1)

                post_with_user_pat(query)

                expect(work_items).to include(
                  'widgets' => include(
                    hash_including(
                      'type' => 'STATUS',
                      'status' => {
                        'id' => 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
                        'name' => 'To do',
                        'iconName' => 'status-waiting',
                        'color' => "#737278",
                        'position' => 0
                      }
                    )
                  )
                )
              end
            end

            context 'with custom lifecycle' do
              let_it_be(:lifecycle) do
                create(:work_item_custom_lifecycle, namespace: group)
              end

              let_it_be(:custom_status) { lifecycle.default_open_status }

              context 'with custom status' do
                it 'returns custom status data' do
                  create(:work_item_type_custom_lifecycle, lifecycle: lifecycle, work_item_type: work_item_type,
                    namespace: group)

                  current_status = create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: work_item_1)

                  post_with_user_pat(query)

                  expect(work_items).to include(
                    'widgets' => include(
                      hash_including(
                        'type' => 'STATUS',
                        'status' => {
                          'id' => "gid://gitlab/WorkItems::Statuses::Custom::Status/#{current_status.custom_status_id}",
                          'name' => custom_status.name,
                          'iconName' => 'status-waiting',
                          'color' => "#737278",
                          'position' => 0
                        }
                      )
                    )
                  )
                end
              end

              context 'with mixed statuses' do
                it 'returns correct status data for each work item' do
                  create(:work_item, :task, namespace: group, author: project.creator)

                  create(:work_item_current_status,
                    work_item: work_item_1,
                    system_defined_status_id:
                      lifecycle.default_closed_status.converted_from_system_defined_status_identifier
                  )

                  create(:work_item_type_custom_lifecycle, lifecycle: lifecycle, work_item_type: work_item_type,
                    namespace: group)

                  current_status_2 = create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: work_item_2)

                  post_with_user_pat(query)

                  status_widgets = work_items.filter_map { |item| item['widgets'].find { |w| w['type'] == 'STATUS' } }

                  expect(status_widgets).to include(
                    hash_including(
                      'type' => 'STATUS',
                      'status' => hash_including(
                        'id' => "gid://gitlab/WorkItems::Statuses::Custom::Status/#{lifecycle.default_closed_status_id}"
                      )
                    ),
                    hash_including(
                      'type' => 'STATUS',
                      'status' => hash_including(
                        'id' => "gid://gitlab/WorkItems::Statuses::Custom::Status/#{current_status_2.custom_status_id}"
                      )
                    ),
                    hash_including(
                      'type' => 'STATUS',
                      'status' => hash_including(
                        'id' => "gid://gitlab/WorkItems::Statuses::Custom::Status/#{lifecycle.default_open_status_id}"
                      )
                    )
                  )
                end

                it 'avoids N+1 queries', :use_sql_query_cache do
                  create(:work_item_current_status, :system_defined, work_item: work_item_1)

                  create(:work_item_type_custom_lifecycle, lifecycle: lifecycle, work_item_type: work_item_type,
                    namespace: group)

                  create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: work_item_2)

                  control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
                    post_graphql(query, current_user: current_user)
                  end

                  additional_work_item_1 = create(:work_item, :task, project: project)
                  additional_work_item_2 = create(:work_item, :task, project: project)

                  create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: additional_work_item_1)
                  create(:work_item_current_status, :custom, custom_status: custom_status,
                    work_item: additional_work_item_2)

                  expect do
                    post_graphql(query, current_user: current_user)
                  end.not_to exceed_query_limit(control).allow_skip_cache_inconsistency
                end
              end
            end
          end

          context 'without current statuses' do
            it 'returns default status data' do
              post_with_user_pat(query)

              expect(work_items).to include(
                'widgets' => include(
                  hash_including(
                    'type' => 'STATUS',
                    'status' => {
                      'id' => 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
                      'name' => 'To do',
                      'iconName' => 'status-waiting',
                      'color' => "#737278",
                      'position' => 0
                    }
                  )
                )
              )
            end

            it_behaves_like 'checks for N+1 queries'
          end
        end

        context 'when feature is unlicensed' do
          before do
            stub_licensed_features(epics: true, subepics: true, work_item_status: false)

            post_with_user_pat(query)
          end

          it 'does not return status widget' do
            expect(work_items).not_to include(
              'widgets' => include(
                hash_including(
                  'type' => 'STATUS'
                )
              )
            )
          end
        end
      end

      context 'when querying the notifications widget' do
        let(:fields) do
          <<~GRAPHQL
            nodes {
              id
              features {
                notifications {
                  subscribed
                }
              }
            }
          GRAPHQL
        end

        it 'returns correct subscription status for group-level work items' do
          create(:subscription, subscribable: group_work_item, user: current_user,
            project: nil, subscribed: true)

          post_with_user_pat(query)

          expect_graphql_errors_to_be_empty

          items_data = graphql_data_at(:group, :workItems, :nodes)
          subscription_data = items_data.to_h do |item|
            [item['id'], item.dig('features', 'notifications', 'subscribed')]
          end

          expect(subscription_data[group_work_item.to_gid.to_s]).to be true
        end

        it 'returns false for anonymous users' do
          post_graphql(query, current_user: nil)

          expect_graphql_errors_to_be_empty

          items_data = graphql_data_at(:group, :workItems, :nodes)
          subscription_data = items_data.to_h do |item|
            [item['id'], item.dig('features', 'notifications', 'subscribed')]
          end

          expect(subscription_data[group_work_item.to_gid.to_s]).to be false
        end
      end

      context 'when querying for WorkItemWidgetCustomFields' do
        include_context 'with group configured with custom fields'

        let_it_be(:cf_work_item) do
          create(:work_item, work_item_type: issue_type, namespace: group, author: project.creator)
        end

        let(:query) do
          graphql_query_for(
            :group, { full_path: group.full_path },
            query_graphql_field(:work_items, {}, <<~FIELDS)
              nodes {
                id
                widgets {
                  type
                  ... on WorkItemWidgetCustomFields {
                    customFieldValues {
                      customField {
                        id
                        createdBy { id }
                        updatedBy { id }
                        selectOptions { id }
                        workItemTypes { id }
                      }
                      ... on WorkItemTextFieldValue { value }
                      ... on WorkItemNumberFieldValue { value }
                      ... on WorkItemSelectFieldValue { selectedOptions { id } }
                    }
                  }
                }
              }
            FIELDS
          )
        end

        before do
          stub_licensed_features(custom_fields: true, epics: true)

          create(:work_item_text_field_value, work_item: cf_work_item, custom_field: text_field, value: 'text value')
          create(:work_item_select_field_value, work_item: cf_work_item, custom_field: multi_select_field,
            custom_field_select_option: multi_select_option_1)
        end

        it 'avoids N+1 queries', :use_sql_query_cache do
          post_graphql(query, current_user: current_user) # Warmup

          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, current_user: current_user)
          end
          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:group, :work_items, :nodes).size).to eq(1)

          create_list(:work_item, 2, work_item_type: issue_type, namespace: group,
            author: project.creator).each do |additional_work_item|
            create(:work_item_text_field_value, work_item: additional_work_item, custom_field: text_field,
              value: 'more text')
            create(:work_item_number_field_value, work_item: additional_work_item, custom_field: number_field,
              value: 7)
            create(:work_item_select_field_value, work_item: additional_work_item, custom_field: multi_select_field,
              custom_field_select_option: multi_select_option_1)
          end

          expect do
            post_graphql(query, current_user: current_user)
          end.not_to exceed_all_query_limit(control)
          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:group, :work_items, :nodes).size).to eq(3)
        end
      end
    end
  end

  context 'when querying WorkItemWidgetLinkedItems' do
    let_it_be(:private_group) { create(:group, :private, reporters: reporter) }
    let_it_be(:work_items) { create_list(:work_item, 2, :issue, namespace: group, author: project.creator) }
    let_it_be(:related_items) { create_list(:work_item, 3, namespace: private_group, author: project.creator) }
    let_it_be(:blocked_items) { create_list(:work_item, 3, namespace: private_group, author: project.creator) }
    let_it_be(:blocking_items) { create_list(:work_item, 3, namespace: private_group, author: project.creator) }

    let(:work_items_data) { graphql_data_at(:group, :workItems, :nodes) }

    let(:item_filter_params) { { iids: [work_items[0].iid.to_s, work_items[1].iid.to_s] } }
    let(:linked_type_filter) { '' }

    let(:fields) do
      <<~GRAPHQL
        nodes {
          widgets {
            type
            ... on WorkItemWidgetLinkedItems {
              linkedItems#{linked_type_filter} {
                nodes {
                  linkType
                  workItem { id }
                }
              }
            }
          }
        }
      GRAPHQL
    end

    before_all do
      create(:work_item_link, source: work_items[0], target: related_items[0], link_type: 'relates_to')
      create(:work_item_link, source: work_items[1], target: related_items[1], link_type: 'relates_to')
      create(:work_item_link, source: work_items[0], target: blocked_items[0], link_type: 'blocks')
      create(:work_item_link, source: work_items[1], target: blocked_items[1], link_type: 'blocks')
      create(:work_item_link, source: blocking_items[0], target: work_items[0], link_type: 'blocks')
      create(:work_item_link, source: blocking_items[1], target: work_items[1], link_type: 'blocks')
    end

    before do
      stub_licensed_features(epics: true)
    end

    context 'when user is not authorized to read linked items' do
      it 'returns empty linked items data' do
        post_with_user_pat(query)

        expect(work_items_data).to include(
          'widgets' => include(
            hash_including(
              'type' => 'LINKED_ITEMS',
              'linkedItems' => { 'nodes' => [] }
            )
          )
        )
      end
    end

    context 'when user is authorized to read linked items' do
      let(:current_user) { reporter }

      it 'returns linked items data' do
        post_with_user_pat(query)

        expect(work_items_data).to include(
          hash_including(
            'widgets' => include(
              'type' => 'LINKED_ITEMS',
              'linkedItems' => { 'nodes' => [
                { 'linkType' => 'is_blocked_by', 'workItem' => { 'id' => blocking_items[1].to_global_id.to_s } },
                { 'linkType' => 'blocks', 'workItem' => { 'id' => blocked_items[1].to_global_id.to_s } },
                { 'linkType' => 'relates_to', 'workItem' => { 'id' => related_items[1].to_global_id.to_s } }
              ] }
            )
          ),
          hash_including(
            'widgets' => include(
              'type' => 'LINKED_ITEMS',
              'linkedItems' => { 'nodes' => [
                { 'linkType' => 'is_blocked_by', 'workItem' => { 'id' => blocking_items[0].to_global_id.to_s } },
                { 'linkType' => 'blocks', 'workItem' => { 'id' => blocked_items[0].to_global_id.to_s } },
                { 'linkType' => 'relates_to', 'workItem' => { 'id' => related_items[0].to_global_id.to_s } }
              ] }
            )
          )
        )
      end

      context 'when filtering by link type' do
        using RSpec::Parameterized::TableSyntax

        where(:linked_type_filter, :items, :expected_link_type) do
          '(filter: RELATED)'    | ref(:related_items)  | 'relates_to'
          '(filter: BLOCKS)'     | ref(:blocked_items)  | 'blocks'
          '(filter: BLOCKED_BY)' | ref(:blocking_items) | 'is_blocked_by'
        end

        with_them do
          it 'returns linked items data filtered by link type' do
            post_with_user_pat(query)

            expect(work_items_data).to include(
              hash_including(
                'widgets' => include({
                  'type' => 'LINKED_ITEMS',
                  'linkedItems' => { 'nodes' => [
                    { 'linkType' => expected_link_type, 'workItem' => { 'id' => items[0].to_global_id.to_s } }
                  ] }
                })
              ),
              hash_including(
                'widgets' => include({
                  'type' => 'LINKED_ITEMS',
                  'linkedItems' => { 'nodes' => [
                    { 'linkType' => expected_link_type, 'workItem' => { 'id' => items[1].to_global_id.to_s } }
                  ] }
                })
              )
            )
          end
        end
      end

      context 'for N+1 queries' do
        shared_examples 'avoids N+1 queries' do
          it 'does not execute extra queries' do
            post_graphql(query, current_user: current_user) # Warmup

            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_graphql(query, current_user: current_user)
            end

            expect_graphql_errors_to_be_empty

            work_item2 = create(:work_item, :issue, namespace: group, author: project.creator)
            create(:work_item_link, source: work_item2, target: related_items[2], link_type: 'relates_to')
            create(:work_item_link, source: work_item2, target: blocked_items[2], link_type: 'blocks')
            create(:work_item_link, source: blocking_items[2], target: work_item2, link_type: 'blocks')

            new_params = { iids: [work_items[0].iid.to_s, work_items[1].iid.to_s, work_item2.iid.to_s] }

            expect do
              post_graphql(query(new_params), current_user: current_user)
            end.not_to exceed_all_query_limit(control)
            expect_graphql_errors_to_be_empty
          end
        end

        it_behaves_like 'avoids N+1 queries'

        context 'with link type filter' do
          let(:linked_type_filter) { '(filter: BLOCKED_BY)' }

          it_behaves_like 'avoids N+1 queries'
        end
      end

      context 'when widget is present for nested work items' do
        let_it_be(:nested_linked_item) { create(:work_item, :issue, namespace: group, author: project.creator) }

        let(:item_filter_params) { { iids: [work_items[0].iid.to_s] } }

        let(:fields) do
          <<~GRAPHQL
            nodes {
              widgets {
                ... on WorkItemWidgetLinkedItems {
                  linkedItems {
                    nodes {
                      linkType
                      workItem {
                        id
                        widgets {
                          ... on WorkItemWidgetLinkedItems {
                            linkedItems {
                              nodes {
                                linkType
                                workItem { id }
                              }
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

        before do
          create(:work_item_link, source: related_items[0], target: nested_linked_item)
        end

        it 'returns nested linked items data' do
          post_with_user_pat(query)

          expect(work_items_data).to include(
            hash_including(
              'widgets' => include('linkedItems' => { 'nodes' => [
                {
                  'linkType' => 'is_blocked_by',
                  'workItem' => { 'id' => blocking_items[0].to_global_id.to_s,
                                  'widgets' => include('linkedItems' => { 'nodes' => [
                                    { 'linkType' => 'blocks',
                                      'workItem' => { 'id' => work_items[0].to_global_id.to_s } }
                                  ] }) }
                },
                {
                  'linkType' => 'blocks',
                  'workItem' => { 'id' => blocked_items[0].to_global_id.to_s,
                                  'widgets' => include('linkedItems' => { 'nodes' => [
                                    { 'linkType' => 'is_blocked_by',
                                      'workItem' => { 'id' => work_items[0].to_global_id.to_s } }
                                  ] }) }
                },
                {
                  'linkType' => 'relates_to',
                  'workItem' => { 'id' => related_items[0].to_global_id.to_s,
                                  'widgets' => include('linkedItems' => { 'nodes' => [
                                    { 'linkType' => 'relates_to',
                                      'workItem' => { 'id' => nested_linked_item.to_global_id.to_s } },
                                    { 'linkType' => 'relates_to',
                                      'workItem' => { 'id' => work_items[0].to_global_id.to_s } }
                                  ] }) }
                }
              ] }
                                  )
            )
          )
        end
      end
    end
  end

  context 'when querying the hierarchy widget rolledUpCountsByType' do
    let_it_be(:epic) { create(:work_item, :epic, namespace: group, author: project.creator) }
    let_it_be(:sub_epic) { create(:work_item, :epic, :closed, namespace: group, author: project.creator) }
    let_it_be(:issue) { create(:work_item, :issue, project: project) }
    let_it_be(:task) { create(:work_item, :task, project: project) }

    let(:fields) do
      <<~GRAPHQL
        nodes {
          id
          widgets {
            ... on WorkItemWidgetHierarchy {
              rolledUpCountsByType {
                workItemType { name }
                countsByState { all opened closed }
              }
            }
          }
        }
      GRAPHQL
    end

    before_all do
      create(:parent_link, work_item_parent: epic, work_item: sub_epic)
      create(:parent_link, work_item_parent: sub_epic, work_item: issue)
      create(:parent_link, work_item_parent: issue, work_item: task)
    end

    before do
      stub_licensed_features(epics: true, subepics: true)
    end

    def counts_for(work_item)
      item_data = work_items_data.find { |item| item['id'] == work_item.to_gid.to_s }
      counts = item_data['widgets'].find { |widget| widget.key?('rolledUpCountsByType') }['rolledUpCountsByType']

      counts.to_h { |entry| [entry.dig('workItemType', 'name'), entry['countsByState']] }
    end

    it 'returns the counts of all descendants for each epic' do
      post_with_user_pat(query)

      expect(counts_for(epic)).to include(
        'Epic' => { 'all' => 1, 'opened' => 0, 'closed' => 1 },
        'Issue' => { 'all' => 1, 'opened' => 1, 'closed' => 0 },
        'Task' => { 'all' => 1, 'opened' => 1, 'closed' => 0 }
      )
      expect(counts_for(sub_epic)).to include(
        'Epic' => { 'all' => 0, 'opened' => 0, 'closed' => 0 },
        'Issue' => { 'all' => 1, 'opened' => 1, 'closed' => 0 },
        'Task' => { 'all' => 1, 'opened' => 1, 'closed' => 0 }
      )
    end

    it 'loads the counts of all work items with one batched query' do
      expect(::WorkItems::ParentLink).to receive(:descendant_counts_by_type_and_state)
        .with(array_including(epic.id, sub_epic.id)).once.and_call_original

      post_with_user_pat(query)
    end

    context 'when the tree has children under another top-level group' do
      let_it_be(:other_group) { create(:group, :public) }
      let_it_be(:other_project) { create(:project, :public, group: other_group, creator: project.creator) }
      let_it_be(:tree_epic) { create(:work_item, :epic, namespace: group, author: project.creator) }
      let_it_be(:other_issue) { create(:work_item, :issue, project: other_project) }
      let_it_be(:other_task) { create(:work_item, :task, :closed, project: other_project) }

      let(:counts_selection) do
        <<~GRAPHQL
          rolledUpCountsByType {
            workItemType { name }
            countsByState { all opened closed }
          }
        GRAPHQL
      end

      let(:tree_query) do
        graphql_query_for(:workItem, { id: tree_epic.to_gid.to_s }, <<~GRAPHQL)
          widgets {
            ... on WorkItemWidgetHierarchy {
              #{counts_selection}
              children { nodes { id widgets { ... on WorkItemWidgetHierarchy { #{counts_selection} } } } }
            }
          }
        GRAPHQL
      end

      before_all do
        create(:parent_link, work_item_parent: tree_epic, work_item: other_issue)
        create(:parent_link, work_item_parent: other_issue, work_item: other_task)
      end

      def tree_counts(hierarchy)
        hierarchy['rolledUpCountsByType'].to_h { |entry| [entry.dig('workItemType', 'name'), entry['countsByState']] }
      end

      it 'returns the counts for the work item and its child in another top-level group', :aggregate_failures do
        post_with_user_pat(tree_query)

        expect_graphql_errors_to_be_empty
        hierarchy = graphql_data['workItem']['widgets'].find { |widget| widget.key?('rolledUpCountsByType') }
        child_hierarchy = hierarchy.dig('children', 'nodes', 0, 'widgets')
          .find { |widget| widget.key?('rolledUpCountsByType') }

        expect(tree_counts(hierarchy)).to include(
          'Issue' => { 'all' => 1, 'opened' => 1, 'closed' => 0 },
          'Task' => { 'all' => 1, 'opened' => 0, 'closed' => 1 }
        )
        expect(tree_counts(child_hierarchy)).to include('Task' => { 'all' => 1, 'opened' => 0, 'closed' => 1 })
      end
    end

    it 'avoids N+1 queries', :use_sql_query_cache do
      post_graphql(query, current_user: current_user) # warm-up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      create_list(:work_item, 2, :epic, namespace: group, author: project.creator).each do |parent|
        child_epic = create(:work_item, :epic, namespace: group, author: project.creator)
        create(:parent_link, work_item_parent: parent, work_item: child_epic)
        create(:parent_link, work_item_parent: child_epic, work_item: create(:work_item, :issue, project: project))
      end

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_all_query_limit(control)
      expect_graphql_errors_to_be_empty
    end
  end

  context 'for epic license checks' do
    let_it_be(:group_work_item) do
      create(:work_item, :epic_with_legacy_epic, namespace: group, author: project.creator)
    end

    context 'when epic license is enabled' do
      before do
        stub_licensed_features(epics: true)
      end

      it 'returns group work items' do
        post_with_user_pat(query)

        work_items = graphql_data_at(:group, :workItems, :nodes)

        expect(work_items.size).to eq(1)
        expect(work_items[0]['workItemType']['name']).to eq('Epic')
      end
    end

    context 'when epic feature is disabled' do
      before do
        stub_licensed_features(epics: false)
      end

      it 'does not return group work items' do
        post_with_user_pat(query)

        expect(graphql_data_at(:group, :workItems, :nodes)).to eq([])
      end
    end
  end

  describe 'with a fine-grained personal access token' do
    let_it_be(:private_group, freeze: false) { create(:group, :private) }
    let_it_be(:token_user, freeze: false) { create(:user, reporter_of: private_group) }
    let_it_be_with_reload(:group_project) do
      create(:project, :private, group: private_group, creator: project.creator)
    end

    let_it_be(:epic) do
      create(:work_item, :epic, namespace: private_group, assignees: [token_user], author: project.creator)
    end

    let_it_be(:project_issue) { create(:work_item, :issue, project: group_project) }
    let_it_be_with_reload(:legacy_pat) { create(:personal_access_token, user: token_user, scopes: %w[api]) }

    let_it_be_with_reload(:pat) do
      create(:granular_pat, user: token_user, boundary: ::Authz::Boundary.for(private_group),
        permissions: [:read_group, :read_work_item])
    end

    let(:query_full_path) { private_group.full_path }
    let(:fields) { 'nodes { id }' }
    let(:work_item_ids) { graphql_data_at(:group, :workItems, :nodes, :id) }

    before do
      stub_licensed_features(epics: true)
    end

    def post_with_token(params, token = pat)
      post_graphql(query(params), token: { personal_access_token: token })
    end

    it 'returns the epics of the group the token is granted' do
      post_with_token({ types: [:EPIC], assignee_usernames: [token_user.username], state: :opened, first: 50 })

      expect_graphql_errors_to_be_empty
      expect(work_item_ids).to contain_exactly(epic.to_gid.to_s)
    end

    it 'returns the work items of the group and of its projects' do
      post_with_token({ include_descendants: true })

      expect_graphql_errors_to_be_empty
      expect(work_item_ids).to contain_exactly(epic.to_gid.to_s, project_issue.to_gid.to_s)
    end

    context 'when the token is not granted Work Item: Read' do
      let_it_be_with_reload(:pat) do
        create(:granular_pat, user: token_user, boundary: ::Authz::Boundary.for(private_group),
          permissions: [:read_group])
      end

      it 'returns no work items' do
        post_with_token({ include_descendants: true })

        expect_graphql_errors_to_be_empty
        expect(work_item_ids).to be_empty
      end
    end

    describe 'N + 1 queries' do
      shared_examples 'resolving the boundaries without N + 1 queries' do
        it 'adds no query for more projects and epics', :use_sql_query_cache do
          post_with_token({ include_descendants: true }, token) # Warmup

          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_with_token({ include_descendants: true }, token)
          end

          expect_graphql_errors_to_be_empty

          create_list(:project, 2, :private, group: private_group, creator: project.creator).each do |project|
            create(:work_item, :issue, project: project)
          end
          create(:work_item, :epic, namespace: private_group, author: project.creator)

          expect do
            post_with_token({ include_descendants: true }, token)
          end.not_to exceed_all_query_limit(control)
          expect_graphql_errors_to_be_empty
          expect(work_item_ids.size).to eq(5)
        end
      end

      context 'with a fine-grained token' do
        let(:token) { pat }

        it_behaves_like 'resolving the boundaries without N + 1 queries'
      end

      context 'with a legacy token' do
        let(:token) { legacy_pat }

        it_behaves_like 'resolving the boundaries without N + 1 queries'
      end

      context 'when querying the parent of each work item' do
        let_it_be(:subgroup) { create(:group, :private, parent: private_group) }
        let_it_be(:subgroup_project) { create(:project, :private, group: subgroup, creator: project.creator) }

        let(:list_params) { { include_descendants: true } }

        shared_examples 'resolving the parent boundaries without N + 1 queries' do
          it 'adds no query for more work items with their own parent', :use_sql_query_cache do
            add_child_with_parent

            post_with_token(list_params, token) # Warmup

            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              post_with_token(list_params, token)
            end
            expect_graphql_errors_to_be_empty

            new_parent_ids = Array.new(2) { add_child_with_parent.to_gid.to_s }

            expect { post_with_token(list_params, token) }.not_to exceed_all_query_limit(control)
            expect_graphql_errors_to_be_empty
            expect(graphql_dig_at(graphql_data_at(:group, :work_items, :nodes), *parent_path).flatten.compact)
              .to include(*new_parent_ids)
          end
        end

        shared_examples 'with each token' do
          context 'with a fine-grained token' do
            let(:token) { pat }

            it_behaves_like 'resolving the parent boundaries without N + 1 queries'
          end

          context 'with a legacy token' do
            let(:token) { legacy_pat }

            it_behaves_like 'resolving the parent boundaries without N + 1 queries'
          end
        end

        {
          'widgets' => [
            'nodes { id widgets { ... on WorkItemWidgetHierarchy { parent { id } } } }', %i[widgets parent id]
          ],
          'features' => ['nodes { id features { hierarchy { parent { id } } } }', %i[features hierarchy parent id]]
        }.each do |selection, (selected_fields, selected_parent_path)|
          context "with the #{selection} field" do
            let(:fields) { selected_fields }
            let(:parent_path) { selected_parent_path }

            context 'with epic parents in the root group' do
              def add_child_with_parent
                create(:work_item, :epic, namespace: private_group, author: project.creator).tap do |parent|
                  create(:parent_link, work_item: create(:work_item, :issue, project: group_project),
                    work_item_parent: parent)
                end
              end

              it_behaves_like 'with each token'
            end

            context 'with epic parents in a subgroup' do
              def add_child_with_parent
                create(:work_item, :epic, namespace: subgroup, author: project.creator).tap do |parent|
                  create(:parent_link, work_item: create(:work_item, :issue, project: subgroup_project),
                    work_item_parent: parent)
                end
              end

              it_behaves_like 'with each token'
            end

            context 'with issue parents in other projects of the group' do
              let(:list_params) { { include_descendants: true, types: [:TASK] } }

              def add_child_with_parent
                other_project = create(:project, :private, group: private_group, creator: project.creator)

                create(:work_item, :issue, project: other_project).tap do |parent|
                  create(:parent_link, work_item: create(:work_item, :task, project: group_project),
                    work_item_parent: parent)
                end
              end

              it_behaves_like 'with each token'
            end
          end
        end
      end
    end
  end

  describe 'license check' do
    let_it_be(:group_issuables) { create_list(:work_item, 10, :epic, namespace: group, author: project.creator) }
    let_it_be(:project_issues) { create_list(:work_item, 5, :issue, project: project) }
    let_it_be(:project_epics) { create_list(:work_item, 5, :epic, project: project) }
    let_it_be(:project_issuables) { project_issues + project_epics }

    let(:field_name) { 'workItems' }
    let(:container_name) { 'group' }
    let(:container) { group }
    let(:count_path) { ['data', container_name, field_name, 'count'] }

    let(:page_size) { 20 }

    subject(:execute) do
      GitlabSchema.execute(
        query,
        context: { current_user: user },
        variables: {
          fullPath: container.full_path,
          first: page_size
        }
      ).to_h
    end

    context 'with group level work items' do
      context 'with group level work item license' do
        before do
          stub_licensed_features(epics: true)
        end

        it_behaves_like 'issuables pagination and count' do
          let(:issuables) { group_issuables }
        end
      end

      context 'without group level work item license' do
        let(:issuables) { group_issuables }

        let(:query) do
          <<~GRAPHQL
            query #{container_name}($fullPath: ID!, $first: Int, $after: String) {
              #{container_name}(fullPath: $fullPath) {
                #{field_name}(first: $first, after: $after) {
                  count
                  edges {
                    node {
                      id
                    }
                  }
                  pageInfo {
                    endCursor
                    hasNextPage
                  }
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_licensed_features(epics: false)
        end

        it 'does not return an error' do
          expect(execute['errors']).to be_nil
        end

        it 'does not return work items' do
          data = execute['data'][container_name]['workItems']

          expect(data['edges']).to be_empty
          expect(data['count']).to eq(0)
        end
      end
    end

    context 'with group and project level work items' do
      let(:work_items_query) do
        <<~GRAPHQL
          query #{container_name}($fullPath: ID!, $first: Int, $after: String) {
            #{container_name}(fullPath: $fullPath) {
              #{field_name}(first: $first, after: $after, includeDescendants: true) {
                count
                edges {
                  node {
                    id
                  }
                }
                pageInfo {
                  endCursor
                  hasNextPage
                }
              }
            }
          }
        GRAPHQL
      end

      context 'with group level work item license' do
        before do
          stub_licensed_features(epics: true)
        end

        it_behaves_like 'issuables pagination and count' do
          let_it_be(:issuables) { [group_issuables, project_issuables].flatten }

          let(:per_page) { 19 }
          let(:query) { work_items_query }
        end

        context 'when project_work_item_epics feature flag is disabled' do
          let_it_be(:issuables) { [group_issuables, project_issues].flatten }

          let(:query) { work_items_query }

          before do
            stub_feature_flags(project_work_item_epics: false)
          end

          it 'does not return an error' do
            expect(execute['errors']).to be_nil
          end

          it 'does not return disabled work item types' do
            data = execute['data'][container_name]['workItems']

            expect(data['count']).to eq(15)
            expect(data['edges'].count).to eq(15)
            expect(data['edges'].map { |node| node.dig('node', 'id') }).to match_array(
              issuables.flat_map(&:to_gid).map(&:to_s)
            )
          end
        end
      end

      context 'without group level work item license' do
        let_it_be(:issuables) { [group_issuables, project_issues] }

        let(:query) { work_items_query }

        before do
          stub_licensed_features(epics: false)
        end

        it 'does not return an error' do
          expect(execute['errors']).to be_nil
        end

        it 'does not return licensed work items' do
          data = execute['data'][container_name]['workItems']

          expect(data['count']).to eq(5)
          expect(data['edges'].count).to eq(5)
          expect(data['edges'].map { |node| node.dig('node', 'id') }).to match_array(
            project_issues.flat_map(&:to_gid).map(&:to_s)
          )
        end
      end
    end
  end

  context 'when skipping authorization' do
    shared_examples  'request with skipped abilities' do |abilities = []|
      it 'authorizes objects as expected' do
        expect_any_instance_of(Gitlab::Graphql::Authorize::ObjectAuthorization) do |authorization|
          expect(authorization).to receive(:ok).with(
            group.work_items.first,
            current_user,
            scope_validator: nil,
            skip_abilities: abilities
          )
        end

        post_with_user_pat(query)
      end
    end

    context 'when authorize_issue_types_in_finder feature flag is enabled' do
      before do
        stub_feature_flags(authorize_issue_types_in_finder: true)
      end

      it_behaves_like 'request with skipped abilities', [:read_work_item]
    end

    context 'when authorize_issue_types_in_finder feature flag is disabled' do
      before do
        stub_feature_flags(authorize_issue_types_in_finder: false)
      end

      it_behaves_like 'request with skipped abilities', []
    end
  end

  def post_with_user_pat(query, as_user = current_user)
    post_graphql(query, token: { personal_access_token: user_pats.fetch(as_user) })
  end

  def query(params = item_filter_params)
    graphql_query_for(
      'group',
      { 'fullPath' => query_full_path },
      query_graphql_field('workItems', params, fields)
    )
  end
end
