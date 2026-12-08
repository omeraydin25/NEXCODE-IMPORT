# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reposition and move issue within board lists', :clean_gitlab_redis_shared_state,
  feature_category: :planning_views do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }

  let_it_be(:group) do
    create(:group, :private).tap do |g|
      g.add_guest(user)
    end
  end

  let_it_be(:project) do
    create(:project, group: group).tap do |p|
      p.add_reporter(user)
    end
  end

  let_it_be(:board) { create(:board, group: group) }
  let_it_be(:epic) do
    create(:epic, group: group).tap { |e| e.work_item.update_columns(relative_position: 1000) }
  end

  let_it_be(:existing_issue1) { create(:labeled_issue, project: project, relative_position: 10) }
  let_it_be(:existing_issue2) { create(:labeled_issue, project: project, relative_position: 50) }
  let_it_be(:issue1) { create(:labeled_issue, project: project, relative_position: 3) }
  let_it_be(:development) { create(:label, project: project, name: 'Development') }
  let_it_be(:testing) { create(:label, project: project, name: 'Testing') }
  let_it_be(:list1)   { create(:list, board: board, label: development, position: 0) }
  let_it_be(:list2)   { create(:list, board: board, label: testing, position: 1) }

  let(:mutation_class) { Mutations::Boards::Issues::IssueMoveList }
  let(:mutation_name) { mutation_class.graphql_name }
  let(:params) { { board_id: board.to_global_id.to_s, project_path: project.full_path, iid: issue1.iid.to_s } }
  let(:issue_move_params) do
    {
      epic_id: epic.to_global_id.to_s,
      move_before_id: existing_issue2.id,
      move_after_id: existing_issue1.id,
      from_list_id: list1.id,
      to_list_id: list2.id
    }
  end

  before do
    stub_licensed_features(epics: true)
  end

  context 'when user can admin issue' do
    context 'when user can read epic' do
      it 'updates issue position and epic' do
        # TODO: remove threshold after epic-work item sync
        # issue: https://gitlab.com/gitlab-org/gitlab/-/issues/438295
        # Was 180. The token's last-used IP is now recorded; CI measures 181.
        # See https://gitlab.com/gitlab-com/gl-infra/production-engineering/-/work_items/29728
        # 181 -> 187: extra work_item_positions reads from the position write-cutover (MR !254713).
        # 187 -> 189: storing the label event reference adds two queries.
        # 189 -> 191: the ProjectPolicy scheduled-for-deletion condition, see
        # https://gitlab.com/groups/gitlab-org/-/work_items/21607.
        # 191 -> 192: resolving project access looks up memberships and shares (!263759).
        allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(192)

        post_graphql_mutation(mutation(params), current_user: user)

        expect(response).to have_gitlab_http_status(:success)
        response_issue = graphql_mutation_response(:issue_move_list)['issue']
        expect(response_issue['iid']).to eq(issue1.iid.to_s)
        expect(response_issue['relativePosition']).to be > existing_issue1.relative_position
        expect(response_issue['relativePosition']).to be < existing_issue2.relative_position
        expect(response_issue['epic']['id']).to eq(epic.to_global_id.to_s)
        expect(response_issue['labels']['nodes'].first['title']).to eq(testing.title)
      end

      context 'when user sets nil epic' do
        let_it_be(:epic_issue) { create(:epic_issue, issue: issue1, epic: epic) }

        let(:issue_move_params) do
          {
            epic_id: nil,
            move_before_id: existing_issue2.id,
            move_after_id: existing_issue1.id
          }
        end

        it 'updates issue position and epic is unassigned' do
          # TODO: remove threshold after epic-work item sync
          # issue: https://gitlab.com/gitlab-org/gitlab/-/issues/438295
          # 111 -> 112: the ProjectPolicy scheduled-for-deletion condition, see
          # https://gitlab.com/groups/gitlab-org/-/work_items/21607.
          # 112 -> 113: the group archived check for admin_parent_link on the epic.
          # 113 -> 114: resolving project access looks up memberships and shares (!263759).
          # 114 -> 118: pinning the epic work item at 1000 avoids collisions; clean shared-state Redis
          # makes Users::ActivityService write last_activity_on every time (+queries), unlike the old run.
          allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(118)

          post_graphql_mutation(mutation(params), current_user: user)

          expect(response).to have_gitlab_http_status(:success)
          response_issue = graphql_mutation_response(:issue_move_list)['issue']
          expect(response_issue['iid']).to eq(issue1.iid.to_s)
          expect(response_issue['relativePosition']).to be > existing_issue1.relative_position
          expect(response_issue['relativePosition']).to be < existing_issue2.relative_position
          expect(response_issue['epic']).to be_nil
        end
      end
    end

    context 'when user can not read epic' do
      let(:confidential_epic) { create(:epic, :confidential, group: group) }

      it 'does not set epic' do
        params[:epic_id] = confidential_epic.to_global_id.to_s
        post_graphql_mutation(mutation(params), current_user: user)

        response_issue = graphql_mutation_response(:issue_move_list)['issue']
        expect(response_issue['epic']).to be_nil
        expect(response_issue['relativePosition']).to eq(3)
        expect(graphql_mutation_response(:issue_move_list)['errors']).to include('Resource not found')
      end
    end
  end

  def mutation(additional_params = {})
    graphql_mutation(mutation_name, issue_move_params.merge(additional_params),
      <<-QL.strip_heredoc
                       clientMutationId
                       issue {
                         iid,
                         relativePosition
                         epic {
                           id
                         }
                         labels {
                           nodes {
                             title
                           }
                         }
                       }
                       errors
      QL
    )
  end
end
