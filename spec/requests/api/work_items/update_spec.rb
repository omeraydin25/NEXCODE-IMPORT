# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::WorkItems::Update, feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, reporters: user) }
  let_it_be(:project) { create(:project, :private, group: group, reporters: user) }
  let_it_be(:work_item) { create(:work_item, :task, project: project) }
  let_it_be(:label) { create(:label, project: project) }
  let_it_be(:milestone) { create(:milestone, project: project) }
  let_it_be_with_reload(:parent_work_item) { create(:work_item, :issue, project: project) }

  before do
    stub_feature_flags(work_item_rest_api: user)
  end

  shared_examples 'work item update endpoint' do
    context 'with an unknown fields value' do
      it 'returns 400 without updating the work item', :aggregate_failures do
        patch api(api_request_path, user), params: { title: 'Updated title', fields: 'bogus' }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('fields does not have a valid value: bogus')
        expect(work_item.reload.title).not_to eq('Updated title')
      end
    end

    context 'with an unknown features value' do
      it 'returns 400 without updating the work item', :aggregate_failures do
        patch api(api_request_path, user), params: {
          title: 'Updated title',
          features: { bogus_feature: { anything: 1 } }
        }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('features does not have a valid value: bogus_feature')
        expect(work_item.reload.title).not_to eq('Updated title')
      end
    end

    context 'with title update' do
      it 'updates the title and returns 200' do
        patch api(api_request_path, user), params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['title']).to eq('Updated title')
        expect(work_item.reload.title).to eq('Updated title')
      end
    end

    context 'when the user reaches the work item update limit', :freeze_time, :clean_gitlab_redis_rate_limiting do
      before do
        stub_application_setting(work_item_update_limit: 1)
      end

      it 'returns 429 and keeps the work item unchanged', :aggregate_failures do
        patch api(api_request_path, user), params: { title: 'first title' }
        expect(response).to have_gitlab_http_status(:ok)

        patch api(api_request_path, user), params: { title: 'second title' }

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(work_item.reload.title).to eq('first title')
      end

      it 'does not throttle another user' do
        other_user = create(:user, reporter_of: group)
        stub_feature_flags(work_item_rest_api: [user, other_user])

        patch api(api_request_path, user), params: { title: 'first title' }
        patch api(api_request_path, other_user), params: { title: 'second title' }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    context 'with confidential update' do
      it 'makes the work item confidential' do
        patch api(api_request_path, user), params: { confidential: true }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload).to be_confidential
      end
    end

    context 'with state_event close' do
      it 'closes the work item' do
        patch api(api_request_path, user), params: { state_event: 'close' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload).to be_closed
      end
    end

    context 'with state_event reopen' do
      before do
        work_item.reload.close! unless work_item.reload.closed?
      end

      it 'reopens the work item' do
        patch api(api_request_path, user), params: { state_event: 'reopen' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload).to be_opened
      end
    end

    context 'with description feature' do
      it 'updates the description and returns it in the response' do
        patch api(api_request_path, user), params: {
          features: { description: { description: 'Updated description' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.dig('features', 'description', 'description')).to eq('Updated description')
        expect(work_item.reload.description).to eq('Updated description')
      end

      it 'ignores undeclared attributes nested in the feature #security', :aggregate_failures do
        incident_type = build(:work_item_system_defined_type, :incident)

        patch api(api_request_path, user), as: :json, params: {
          features: {
            description: {
              description: 'Updated description',
              work_item_type_id: incident_type.id,
              description_html: '<img src=x onerror="alert(1)">',
              cached_markdown_version: 999_999_999,
              skip_markdown_cache_validation: true
            }
          }
        }

        expect(response).to have_gitlab_http_status(:ok)

        work_item.reload
        expect(work_item.work_item_type.base_type).to eq('task')
        expect(work_item.description_html).not_to include('onerror')
        expect(work_item.cached_markdown_version).not_to eq(999_999_999)
      end
    end

    context 'with assignees feature' do
      it 'updates assignees and returns them in the response' do
        patch api(api_request_path, user), params: {
          features: { assignees: { assignee_ids: [user.id] } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.dig('features', 'assignees')).to contain_exactly(
          a_hash_including('id' => user.id)
        )
        expect(work_item.reload.assignee_ids).to contain_exactly(user.id)
      end
    end

    context 'with labels feature' do
      it 'adds labels to the work item' do
        patch api(api_request_path, user), params: {
          features: { labels: { add_label_ids: [label.id] } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.label_ids).to include(label.id)
      end

      it 'removes labels from the work item' do
        work_item.labels << label

        patch api(api_request_path, user), params: {
          features: { labels: { remove_label_ids: [label.id] } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.label_ids).not_to include(label.id)
      end
    end

    context 'with milestone feature' do
      it 'sets the milestone on the work item' do
        patch api(api_request_path, user), params: {
          features: { milestone: { milestone_id: milestone.id } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.dig('features', 'milestone', 'title')).to eq(milestone.title)
        expect(work_item.reload.milestone).to eq(milestone)
      end

      it 'unsets the milestone when milestone_id is null' do
        work_item.update!(milestone: milestone)

        patch api(api_request_path, user), params: {
          features: { milestone: { milestone_id: nil } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.milestone).to be_nil
      end
    end

    context 'with start_and_due_date feature' do
      it 'updates dates and returns them in the response' do
        patch api(api_request_path, user), params: {
          features: { start_and_due_date: { start_date: '2026-05-01', due_date: '2026-06-01' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.dig('features', 'start_and_due_date')).to include(
          'start_date' => '2026-05-01',
          'due_date' => '2026-06-01'
        )
        expect(work_item.reload.start_date.to_s).to eq('2026-05-01')
        expect(work_item.reload.due_date.to_s).to eq('2026-06-01')
      end
    end

    context 'with hierarchy feature' do
      it 'sets the parent work item' do
        # Default 100 -> 104: resolving project access looks up memberships and shares (!263762).
        allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(104)

        patch api(api_request_path, user), params: {
          features: { hierarchy: { parent_id: parent_work_item.id } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.work_item_parent).to eq(parent_work_item)
      end

      it 'returns has_children on the updated work item when the field is requested' do
        create(:parent_link, work_item: work_item, work_item_parent: parent_work_item)

        patch api("#{base_path}/#{parent_work_item.iid}", user),
          params: { title: 'Updated parent', fields: 'has_children' }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to include('title' => 'Updated parent', 'has_children' => true)
      end

      it 'removes the parent work item when parent_id is null' do
        work_item.update!(work_item_parent: parent_work_item)

        patch api(api_request_path, user), params: {
          features: { hierarchy: { parent_id: nil } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.work_item_parent).to be_nil
      end

      it 'returns not_found when the parent work item does not exist' do
        patch api(api_request_path, user), params: {
          features: { hierarchy: { parent_id: non_existing_record_id } }
        }

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['message']).to include("Parent work item #{non_existing_record_id}")
      end
    end

    context 'with notes feature' do
      it 'locks discussion on the work item' do
        patch api(api_request_path, user), params: {
          features: { notes: { discussion_locked: true } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload).to be_discussion_locked
      end
    end

    context 'with notifications feature' do
      it 'subscribes the current user to the work item' do
        patch api(api_request_path, user), params: {
          features: { notifications: { subscribed: true } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.subscribed?(user, project)).to be(true)
      end

      it 'returns the underlying error without raising when the update fails via a callback error' do
        patch api(api_request_path, user), params: {
          features: {
            notifications: { subscribed: true },
            time_tracking: { time_estimate: 'not a duration' }
          }
        }

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
      end
    end

    context 'with current_user_todos feature' do
      it 'adds a to-do for the current user' do
        patch api(api_request_path, user), params: {
          features: { current_user_todos: { action: 'add' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(Todo.pending.where(target: work_item, user: user)).to exist
      end

      it 'marks all todos as done' do
        create(:todo, target: work_item, user: user, state: :pending, project: project, author: user)

        patch api(api_request_path, user), params: {
          features: { current_user_todos: { action: 'mark_as_done' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(Todo.pending.where(target: work_item, user: user)).not_to exist
      end
    end

    context 'with award_emoji feature' do
      it 'adds an emoji reaction to the work item' do
        patch api(api_request_path, user), params: {
          features: { award_emoji: { action: 'add', name: 'thumbsup' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.award_emoji.where(name: 'thumbsup', user: user)).to exist
      end
    end

    context 'with crm_contacts feature' do
      it 'sets CRM contacts on the work item' do
        contact = create(:contact, group: project.group)

        patch api(api_request_path, user), params: {
          features: { crm_contacts: { contact_ids: [contact.id] } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.customer_relations_contacts).to include(contact)
      end
    end

    context 'with time_tracking feature' do
      it 'sets a time estimate on the work item' do
        patch api(api_request_path, user), params: {
          features: { time_tracking: { time_estimate: '2h' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.time_estimate).to eq(7200)
      end

      it 'adds a timelog entry' do
        patch api(api_request_path, user), params: {
          features: {
            time_tracking: {
              timelog: { time_spent: '1h 30m', summary: 'Worked on the task' }
            }
          }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.timelogs.last&.time_spent).to eq(5400)
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(work_item_rest_api: false)
      end

      it 'returns 403' do
        patch api(api_request_path, user), params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when unauthenticated' do
      it 'returns 401' do
        patch api(api_request_path), params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when work item does not exist' do
      it 'returns 404' do
        patch api(base_path + "/#{non_existing_record_iid}", user), params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when user does not have permission to update' do
      let_it_be(:other_user) { create(:user) }

      before do
        stub_feature_flags(work_item_rest_api: other_user)
      end

      it 'returns 404 for private resources' do
        patch api(api_request_path, other_user), params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when feature is not supported by the work item type' do
      it 'returns 400' do
        allow_any_instance_of(WorkItems::TypesFramework::SystemDefined::Type) # rubocop:disable RSpec/AnyInstanceOf -- type instances are recreated per-namespace
          .to receive_messages(widget_classes: [], widget_definitions: [])

        patch api(api_request_path, user), params: { features: { description: { description: 'Some text' } } }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('Following features are not supported by Task type: description')
        expect(json_response['unsupported_features']).to match_array(['description'])
      end
    end

    context 'with invalid state_event value' do
      it 'returns 400' do
        patch api(api_request_path, user), params: { state_event: 'invalid' }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'with lock_version' do
      let(:description_params) { { features: { description: { description: 'new description' } } } }
      let(:read_lock_version) { work_item.reload.lock_version }

      def concurrent_edit
        WorkItem.find(work_item.id).update!(description: 'concurrent edit')
      end

      it 'updates the work item when lock_version is omitted, even after a concurrent edit', :aggregate_failures do
        concurrent_edit

        patch api(api_request_path, user), params: description_params

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.description).to eq('new description')
      end

      it 'updates the work item when lock_version matches', :aggregate_failures do
        patch api(api_request_path, user),
          params: description_params.merge(lock_version: read_lock_version, fields: 'lock_version')

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['lock_version']).to eq(read_lock_version + 1)
        expect(work_item.reload.description).to eq('new description')
      end

      it 'returns 409 and keeps the concurrent edit when lock_version is stale', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit

        patch api(api_request_path, user), params: description_params.merge(lock_version: stale_lock_version)

        expect(response).to have_gitlab_http_status(:conflict)
        expect(work_item.reload.description).to eq('concurrent edit')
      end

      it 'applies a labels-only update without rolling back lock_version when it is stale', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit
        current_lock_version = work_item.reload.lock_version

        patch api(api_request_path, user),
          params: { features: { labels: { add_label_ids: [label.id] } }, lock_version: stale_lock_version }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.label_ids).to include(label.id)
        expect(work_item.lock_version).to eq(current_lock_version)
      end

      it 'returns 409 when closing and changing the description with a stale lock_version', :aggregate_failures do
        stale_lock_version = read_lock_version
        concurrent_edit

        patch api(api_request_path, user),
          params: description_params.merge(state_event: 'close', lock_version: stale_lock_version)

        expect(response).to have_gitlab_http_status(:conflict)
        expect(work_item.reload.description).to eq('concurrent edit')
      end

      it 'returns 400 when lock_version is out of range for the column' do
        patch api(api_request_path, user),
          params: description_params.merge(lock_version: Gitlab::Database::MAX_INT_VALUE + 1)

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'returns 400 when lock_version is null', :aggregate_failures do
        patch api(api_request_path, user), params: description_params.merge(lock_version: nil), as: :json

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(work_item.reload.description).not_to eq('new description')
      end
    end
  end

  describe 'PATCH /namespaces/:id/-/work_items/:work_item_iid' do
    let(:base_path) { "/namespaces/#{CGI.escape(project.project_namespace.full_path)}/-/work_items" }
    let(:api_request_path) { "#{base_path}/#{work_item.iid}" }

    it_behaves_like 'work item update endpoint'

    it_behaves_like 'authorizing granular token permissions', :update_work_item do
      let(:boundary_object) { project }
      let(:request) do
        patch api("/namespaces/#{CGI.escape(project.project_namespace.full_path)}/-/work_items/#{work_item.iid}",
          personal_access_token: pat),
          params: { title: 'Updated title' }
      end
    end

    context 'when namespace is a user namespace' do
      let_it_be(:user_namespace) { create(:namespace, owner: user) }

      it 'returns 404' do
        patch api("/namespaces/#{CGI.escape(user_namespace.full_path)}/-/work_items/1", user),
          params: { title: 'Updated' }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'PATCH /projects/:id/-/work_items/:work_item_iid' do
    let(:base_path) { "/projects/#{project.id}/-/work_items" }
    let(:api_request_path) { "#{base_path}/#{work_item.iid}" }

    it_behaves_like 'work item update endpoint'

    it_behaves_like 'authorizing granular token permissions', :update_work_item do
      let(:boundary_object) { project }
      let(:request) do
        patch api("/projects/#{project.id}/-/work_items/#{work_item.iid}", personal_access_token: pat),
          params: { title: 'Updated title' }
      end
    end

    context 'when a granular token sends a project_id for the project in its boundary' do
      let_it_be(:project_outside_path) { create(:project, :private, reporters: user) }

      it_behaves_like 'work item route checking the token boundary against the path', :update_work_item do
        let(:token_owner) { user }
        let(:container_outside_path) { project_outside_path }
        let(:work_item_in_path) { work_item }
        let(:request_with_container_param) do
          ->(pat) do
            patch api(api_request_path, personal_access_token: pat),
              params: { project_id: project_outside_path.id, title: 'Renamed through another boundary' }
          end
        end
      end
    end

    it 'supports URL-encoded project full paths' do
      patch api("/projects/#{CGI.escape(project.full_path)}/-/work_items/#{work_item.iid}", user),
        params: { title: 'URL encoded path update' }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it_behaves_like 'allows access with the ai_workflows scope' do
      let(:api_request) do
        patch api(api_request_path, oauth_access_token: oauth_token), params: { title: 'Updated title' }
      end

      it 'updates the work item' do
        api_request

        expect(work_item.reload.title).to eq('Updated title')
      end
    end

    context 'when create_note_email is requested' do
      # Only `fields`: PATCH accepts a request with nothing to change (work_items_update_params has no
      # at_least_one_of), so a token could read the address without making any edit.
      let(:fields_only_params) { { fields: 'id,create_note_email' } }

      # The address only renders when incoming email is enabled with a %{key} placeholder;
      # without this, every example would get nil and the negative ones would pass without the fix.
      before do
        stub_incoming_email_setting(enabled: true, address: 'incoming+%{key}@example.com')
      end

      it 'renders the address for an api-scoped token' do
        patch api(api_request_path, user), params: fields_only_params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['create_note_email']).to include(user.incoming_email_token)
      end

      it 'renders the address for a granular token that can add comments' do
        update_and_comment_pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %i[update_work_item create_issue_note].map do |permission|
            ::Authz::PermissionGroups::Assignable.for_permission(permission).first.name
          end)

        patch api(api_request_path, personal_access_token: update_and_comment_pat), params: fields_only_params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['create_note_email']).to include(user.incoming_email_token)
      end

      # The address embeds the user's incoming email token, which an ai_workflows-only token must not obtain.
      it 'does not render the address for an ai_workflows-only token', :aggregate_failures do
        oauth_token = create(:oauth_access_token, user: user, scopes: [:ai_workflows])

        patch api(api_request_path, oauth_access_token: oauth_token), params: fields_only_params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['create_note_email']).to be_nil
        expect(response.body).not_to include(user.incoming_email_token)
      end

      # Sending email creates notes, so a token without create_issue_note must not obtain the address.
      it 'does not render the address for a granular token without create_issue_note', :aggregate_failures do
        update_only_pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: [::Authz::PermissionGroups::Assignable.for_permission(:update_work_item).first.name])

        patch api(api_request_path, personal_access_token: update_only_pat), params: fields_only_params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['create_note_email']).to be_nil
        expect(response.body).not_to include(user.incoming_email_token)
      end
    end

    context 'with add_label_ids limit validation' do
      it 'returns 400 when more than 30 label IDs are provided' do
        patch api(api_request_path, user), params: {
          features: { labels: { add_label_ids: Array.new(31, label.id) } }
        }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('must contain at most 30 items')
      end
    end
  end

  describe 'PATCH /groups/:id/-/work_items/:work_item_iid' do
    it 'returns not found for groups without epics license' do
      patch api("/groups/#{group.id}/-/work_items/1", user), params: { title: 'Updated' }

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end
end
