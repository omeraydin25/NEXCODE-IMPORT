# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::EpicIssues, feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, :public, group: group) }
  let_it_be(:epic) { create(:epic, group: group) }
  let_it_be_with_reload(:issue) { create(:issue, project: project) }
  let_it_be(:confidential_epic) { create(:epic, :confidential, group: group) }
  let_it_be(:confidential_issue) { create(:issue, :confidential, project: project) }

  shared_examples 'user with insufficient permissions' do
    context 'when user does not have admin_issue_relation permissions for issue' do
      before do
        group.add_guest(user)
      end

      it 'returns 403 forbidden error' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'without permissions to read the epic' do
      before do
        project.add_reporter(user)
      end

      it 'returns 403 forbidden error' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end

  describe 'GET /groups/:id/epics/:epic_iid/issues' do
    let(:url) { "/groups/#{group.path}/epics/#{epic.iid}/issues" }

    context 'when epics feature is disabled' do
      it 'returns 403 forbidden error' do
        group.add_developer(user)

        get api(url, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when epics feature is enabled' do
      before do
        stub_licensed_features(epics: true)
      end

      context 'when an error occurs' do
        it 'returns 401 unauthorized error for non authenticated user' do
          get api(url)

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        it 'returns 404 not found error for a user without permissions to see the group' do
          project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)

          get api(url, user)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the request is correct' do
        let_it_be(:issues) { create_list(:issue, 2, project: project) }
        let_it_be(:epic_issue1) { create(:epic_issue, epic: epic, issue: issues[0]) }
        let_it_be(:epic_issue2) { create(:epic_issue, epic: epic, issue: issues[1]) }

        def perform_request(params = {})
          get api(url, user), params: params
        end

        it 'responds 200 and matches the response schema' do
          perform_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to match_response_schema('public_api/v4/epic_issues', dir: 'ee')
          expect(response.parsed_body.size).to eq(2)
        end

        it 'accepts pagination params' do
          perform_request({ per_page: 1 })

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to match_response_schema('public_api/v4/epic_issues', dir: 'ee')
          expect(response.parsed_body.size).to eq(1)
        end

        it_behaves_like 'authorizing granular token permissions', :read_epic_issue do
          let(:boundary_object) { group }
          let(:request) { get api(url, personal_access_token: pat) }

          before do
            group.add_developer(user)
          end
        end

        context 'when a child has a parent link without a legacy epic_issues row' do
          let_it_be(:orphaned_issue) { create(:issue, project: project) }
          let_it_be(:orphaned_link) do
            create(:parent_link, work_item: WorkItem.find(orphaned_issue.id), work_item_parent: epic.work_item)
          end

          it 'exposes a null epic_issue_id instead of failing the whole page', :aggregate_failures do
            perform_request

            expect(response).to have_gitlab_http_status(:ok)
            expect(response).to match_response_schema('public_api/v4/epic_issues', dir: 'ee')
            expect(response.parsed_body.size).to eq(3)

            orphaned, siblings = response.parsed_body.partition { |item| item['id'] == orphaned_issue.id }

            expect(orphaned.first['epic_issue_id']).to be_nil
            expect(siblings.map { |item| item['epic_issue_id'] }).to match_array([epic_issue1.id, epic_issue2.id])
          end
        end

        context 'returns multiple issues without performing N + 1' do
          it 'returns multiple issues without performing N + 1' do
            perform_request

            control = ActiveRecord::QueryRecorder.new { perform_request }

            issue = create(:issue, project: project)
            create(:epic_issue, epic: epic, issue: issue)

            # Existing N + 1 for calculating subscribed? field: https://gitlab.com/gitlab-org/gitlab/-/issues/325898
            expect { perform_request }.not_to exceed_query_limit(control).with_threshold(2)
          end
        end

        context 'with private and confidential issues' do
          let_it_be(:private_project) { create(:project, :private, group: group) }
          let_it_be(:private_issue) { create(:issue, project: private_project) }
          let_it_be(:confidential_child_issue) { create(:issue, :confidential, project: project) }
          let_it_be(:epic_issue3) { create(:epic_issue, epic: epic, issue: private_issue) }
          let_it_be(:epic_issue4) { create(:epic_issue, epic: epic, issue: confidential_child_issue) }

          it 'excludes them from the response', :aggregate_failures do
            perform_request

            expect(response).to have_gitlab_http_status(:ok)

            returned_ids = response.parsed_body.pluck('id')
            expect(returned_ids).to match_array(issues.map(&:id))
            expect(returned_ids).not_to include(private_issue.id, confidential_child_issue.id)
          end

          context 'when the user has access to the private project' do
            before do
              private_project.add_guest(user)
            end

            it 'includes the issue from that project but still excludes confidential issues', :aggregate_failures do
              perform_request

              returned_ids = response.parsed_body.pluck('id')
              expect(returned_ids).to include(private_issue.id)
              expect(returned_ids).not_to include(confidential_child_issue.id)
            end
          end
        end
      end
    end
  end

  describe 'POST /groups/:id/epics/:epic_iid/issues' do
    let(:url) { "/groups/#{group.path}/epics/#{epic.iid}/issues/#{issue.id}" }

    context 'when epics feature is disabled' do
      it 'returns 403 forbidden error' do
        group.add_developer(user)

        post api(url, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when epics feature is enabled' do
      before do
        stub_licensed_features(epics: true)
      end

      context 'when an error occurs' do
        it 'returns 401 unauthorized error for non authenticated user' do
          post api(url)

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        it 'returns 404 not found error for a user without permissions to see the group' do
          project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          put api(url, user)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it_behaves_like 'user with insufficient permissions' do
          let(:url) { "/groups/#{group.path}/epics/#{confidential_epic.iid}/issues/#{confidential_issue.id}" }
          let(:request) { post api(url, user) }
        end
      end

      context 'when the request is correct' do
        before do
          # TODO: remove threshold after epic-work item sync
          # issue: https://gitlab.com/gitlab-org/gitlab/-/issues/438295
          # 140 -> 143: resolving project access looks up memberships and shares (!263759).
          allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(143)
          group.add_guest(user)
        end

        it 'returns 201 status and is successful' do
          expect { post api(url, user) }.to change { EpicIssue.count }.by(1)

          epic_issue = EpicIssue.last

          expect(response).to have_gitlab_http_status(:created)
          expect(response).to match_response_schema('public_api/v4/epic_issue_link', dir: 'ee')
          expect(epic_issue.issue).to eq(issue)
          expect(epic_issue.epic).to eq(epic)
        end

        it_behaves_like 'authorizing granular token permissions', :create_epic_issue do
          let(:boundary_object) { group }
          let(:request) { post api(url, personal_access_token: pat) }
        end

        context 'when the user is rate limited', :clean_gitlab_redis_rate_limiting do
          before do
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:work_item_hierarchy_add_children, scope: { user: user }, cost: 1)
              .and_return(true)
          end

          it 'returns 429 and does not add the issue' do
            expect { post api(url, user) }.not_to change { EpicIssue.count }

            expect(response).to have_gitlab_http_status(:too_many_requests)
            expect(json_response['message']['error'])
              .to eq('This endpoint has been requested too many times. Try again later.')
          end
        end

        context 'when the user is over the limit and the feature flag is disabled',
          :clean_gitlab_redis_rate_limiting do
          let(:log_state) do
            'applimiter_work_item_hierarchy_add_children:limit_work_item_hierarchy_add_children_by_user_log:log'
          end

          before do
            stub_feature_flags(work_item_hierarchy_add_children_limits: false)
            stub_application_setting(work_item_hierarchy_add_children_limit: 1)
            Gitlab::ApplicationRateLimiter.throttled?(:work_item_hierarchy_add_children, scope: { user: user })
          end

          it 'adds the issue and logs the request', :aggregate_failures do
            # RequestStore::Middleware clears the store when the request ends, so read the state while it runs.
            states = []
            allow(Gitlab::Instrumentation::RateLimitState).to receive(:track).and_wrap_original do |original, *args|
              original.call(*args)
              states.concat(Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, []))
            end

            expect { post api(url, user) }.to change { EpicIssue.count }.by(1)

            expect(response).to have_gitlab_http_status(:created)
            expect(states).to include(log_state)
          end
        end

        context 'when issue project is not under the epic group' do
          before do
            other_project = create(:project)
            issue.update_attribute(:project, other_project)

            group.add_developer(user)
            other_project.add_developer(user)
          end

          it 'returns 201 status and is successful' do
            expect { post api(url, user) }.to change { EpicIssue.count }.by(1)

            epic_issue = EpicIssue.last

            expect(response).to have_gitlab_http_status(:created)
            expect(epic_issue.issue).to eq(issue)
            expect(epic_issue.epic).to eq(epic)
          end
        end
      end
    end
  end

  describe 'DELETE /groups/:id/epics/:epic_iid/issues/:epic_issue_id"' do
    let(:url) { "/groups/#{group.path}/epics/#{epic.iid}/issues/#{epic_issue.id}" }
    let_it_be_with_reload(:epic_issue) { create(:epic_issue, epic: epic, issue: issue) }

    context 'when epics feature is disabled' do
      it 'returns 403 forbidden error' do
        group.add_developer(user)

        post api(url, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when epics feature is enabled' do
      before do
        stub_licensed_features(epics: true)
      end

      context 'when an error occurs' do
        it 'returns 401 unauthorized error for non authenticated user' do
          delete api(url)

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        it 'returns 404 not found error for a user without permissions to see the group' do
          project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)

          delete api(url, user)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it_behaves_like 'user with insufficient permissions' do
          let_it_be(:epic_issue2) { create(:epic_issue, epic: confidential_epic, issue: confidential_issue) }
          let(:url) { "/groups/#{group.path}/epics/#{confidential_epic.iid}/issues/#{epic_issue2.id}" }
          let(:request) { delete api(url, user) }
        end

        context 'when epic_issue association does not include the epic in the url' do
          before do
            other_group = create(:group)
            other_group_epic = create(:epic, group: other_group)
            epic_issue.update_attribute(:epic, other_group_epic)

            group.add_guest(user)
            other_group.add_guest(user)
          end

          it 'returns 404 not found error' do
            delete api(url, user)

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end

      context 'when the request is correct' do
        before do
          group.add_guest(user)
        end

        it 'returns 200 status' do
          delete api(url, user)

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'matches the response schema' do
          delete api(url, user)

          expect(response).to match_response_schema('public_api/v4/epic_issue_link', dir: 'ee')
        end

        it 'removes the association' do
          expect { delete api(url, user) }.to change { EpicIssue.count }.from(1).to(0)
        end

        it_behaves_like 'authorizing granular token permissions', :delete_epic_issue do
          let(:boundary_object) { group }
          let(:request) { delete api(url, personal_access_token: pat) }
        end
      end
    end
  end

  describe 'PUT /groups/:id/epics/:epic_iid/issues/:epic_issue_id' do
    let_it_be(:issue2) { create(:issue, project: project) }
    let_it_be(:epic_issue1) { create(:epic_issue, epic: epic, issue: issue, relative_position: 1) }
    let_it_be(:epic_issue2) { create(:epic_issue, epic: epic, issue: issue2, relative_position: 2) }

    let(:url) { "/groups/#{group.path}/epics/#{epic.iid}/issues/#{epic_issue1.id}?move_after_id=#{epic_issue2.id}" }

    context 'when epics feature is disabled' do
      it 'returns 403 forbidden error' do
        group.add_developer(user)
        put api(url, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when epics feature is enabled' do
      before do
        stub_licensed_features(epics: true)
      end

      def perform_request
        put api(url, user)
      end

      context 'when an error occurs' do
        it 'returns 401 unauthorized error for non authenticated user' do
          put api(url)

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        it 'returns 404 not found error for a user without permissions to see the group' do
          project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          put api(url, user)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'returns 404 not found error for the link of another epic' do
          group.add_guest(user)
          another_epic = create(:epic, group: group)
          url = "/groups/#{group.path}/epics/#{another_epic.iid}/issues/#{epic_issue1.id}?move_after_id=#{epic_issue2.id}"

          put api(url, user)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        context 'with insufficient permissions' do
          let_it_be(:confidential_issue2) { create(:issue, :confidential, project: project) }
          let_it_be(:epic_issue1) { create(:epic_issue, epic: epic, issue: confidential_issue, relative_position: 1) }
          let_it_be(:epic_issue2) { create(:epic_issue, epic: epic, issue: confidential_issue2, relative_position: 2) }

          before do
            group.add_guest(user)
          end

          it 'returns 403 forbidden error for a user who can not move the issue' do
            put api(url, user)

            expect(response).to have_gitlab_http_status(:forbidden)
          end
        end
      end

      context 'when the request is correct' do
        before do
          group.add_guest(user)
          perform_request
        end

        it 'returns 200 status' do
          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'updates the positions values' do
          expect(epic_issue1.reload.relative_position).to be < epic_issue2.relative_position
        end

        it 'matches the response schema' do
          expect(response).to match_response_schema('public_api/v4/epic_issues', dir: 'ee')
        end

        it_behaves_like 'authorizing granular token permissions', :update_epic_issue do
          let(:boundary_object) { group }
          let(:request) { put api(url, personal_access_token: pat) }
        end

        context 'when there are issues the user does not have access to' do
          let_it_be(:confidential_issue3) { create(:issue, :confidential, project: project) }
          let_it_be(:epic_issue3) do
            create(:epic_issue, epic: epic, issue: confidential_issue3, relative_position: 3)
          end

          it 'excludes the inaccessible issue from the response', :aggregate_failures do
            issue_ids = [issue.id, issue2.id]
            returned_ids = response.parsed_body.pluck('id')

            expect(response).to have_gitlab_http_status(:ok)
            expect(returned_ids).to match_array(issue_ids)
            expect(returned_ids).not_to include(confidential_issue3.id)
          end
        end
      end
    end
  end
end
