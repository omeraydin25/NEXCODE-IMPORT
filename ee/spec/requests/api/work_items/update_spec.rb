# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::WorkItems::Update, feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, reporters: user) }
  let_it_be(:project) { create(:project, :private, group: group, reporters: user) }
  let_it_be(:work_item) { create(:work_item, :task, project: project) }

  before do
    stub_feature_flags(work_item_rest_api: true)
  end

  describe 'PATCH /projects/:id/-/work_items/:work_item_iid' do
    let(:api_request_path) { "/projects/#{project.id}/-/work_items/#{work_item.iid}" }

    context 'with health_status feature' do
      let_it_be(:issue_work_item) { create(:work_item, :issue, project: project) }
      let(:api_request_path) { "/projects/#{project.id}/-/work_items/#{issue_work_item.iid}" }

      before do
        stub_licensed_features(issuable_health_status: true)
      end

      it 'updates the health status' do
        patch api(api_request_path, user), params: {
          features: { health_status: { health_status: 'on_track' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(issue_work_item.reload.health_status).to eq('on_track')
      end
    end

    context 'with iteration feature' do
      let_it_be(:iteration_cadence) { create(:iterations_cadence, group: group) }
      let_it_be(:iteration) { create(:iteration, iterations_cadence: iteration_cadence) }

      before do
        stub_licensed_features(iterations: true)
      end

      it 'sets the iteration on the work item' do
        patch api(api_request_path, user), params: {
          features: { iteration: { iteration_id: iteration.id } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.iteration).to eq(iteration)
      end

      it 'unsets the iteration when iteration_id is null' do
        work_item.update!(iteration: iteration)

        patch api(api_request_path, user), params: {
          features: { iteration: { iteration_id: nil } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.iteration).to be_nil
      end

      it 'returns not found for a non-existent iteration ID' do
        patch api(api_request_path, user), params: {
          features: { iteration: { iteration_id: non_existing_record_id } }
        }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'returns not found for an iteration outside the work item group hierarchy' do
        other_group = create(:group, :private)
        other_cadence = create(:iterations_cadence, group: other_group)
        other_iteration = create(:iteration, iterations_cadence: other_cadence)

        patch api(api_request_path, user), params: {
          features: { iteration: { iteration_id: other_iteration.id } }
        }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      context 'when the iterations license is disabled' do
        before do
          stub_licensed_features(iterations: false)
        end

        it 'silently ignores the iteration widget and succeeds' do
          patch api(api_request_path, user), params: {
            features: { iteration: { iteration_id: iteration.id } }
          }

          expect(response).to have_gitlab_http_status(:ok)
          expect(work_item.reload.iteration).to be_nil
        end
      end
    end

    context 'with weight feature' do
      before do
        stub_licensed_features(issue_weights: true)
      end

      it 'updates the weight' do
        patch api(api_request_path, user), params: {
          features: { weight: { weight: 8 } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.weight).to eq(8)
      end

      it 'unsets the weight when weight is null' do
        work_item.update!(weight: 5)

        patch api(api_request_path, user), params: {
          features: { weight: { weight: nil } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.weight).to be_nil
      end
    end

    context 'with progress feature' do
      let_it_be(:objective_work_item) { create(:work_item, :objective, project: project) }
      let(:api_request_path) { "/projects/#{project.id}/-/work_items/#{objective_work_item.iid}" }

      before do
        stub_licensed_features(okrs: true)
      end

      it 'updates the progress' do
        patch api(api_request_path, user), params: {
          features: { progress: { current_value: 50 } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(objective_work_item.reload.progress&.current_value).to eq(50)
      end

      it 'updates progress with start and end values' do
        patch api(api_request_path, user), params: {
          features: { progress: { current_value: 3, start_value: 0, end_value: 10 } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        progress = objective_work_item.reload.progress
        expect(progress&.current_value).to eq(3)
        expect(progress&.start_value).to eq(0)
        expect(progress&.end_value).to eq(10)
      end
    end

    context 'with status feature' do
      before do
        stub_licensed_features(work_item_status: true)
      end

      it 'updates the work item with a system-defined status' do
        status = WorkItems::Statuses::SystemDefined::Status.all.first

        patch api(api_request_path, user), params: {
          features: { status: { status_id: status.id } }
        }

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'updates the work item with a custom status' do
        lifecycle = create(:work_item_custom_lifecycle, :for_tasks, namespace: group)
        custom_status = lifecycle.default_open_status

        patch api(api_request_path, user), params: {
          features: { status: { status_id: custom_status.id } }
        }

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'returns not found for a non-existent status ID' do
        patch api(api_request_path, user), params: {
          features: { status: { status_id: non_existing_record_id } }
        }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'accepts null status_id' do
        patch api(api_request_path, user), params: {
          features: { status: { status_id: nil } }
        }

        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'with a status name', :aggregate_failures do
        let_it_be(:custom_group) { create(:group, :private, reporters: user) }
        let_it_be(:custom_project) { create(:project, :private, group: custom_group) }
        let_it_be(:guest) { create(:user, guest_of: [group, custom_group]) }

        def patch_status(item, params, as: user)
          patch api("/projects/#{item.project.id}/-/work_items/#{item.iid}", as), params: params, as: :json
        end

        def current_status_name(item)
          item.reload.status_with_fallback&.name
        end

        def valid_names_in_message
          json_response['message'][/Valid statuses are: (.*)\.\z/, 1].split(', ')
        end

        shared_examples 'setting a status by name' do
          it 'sets the status for an exact name' do
            patch_status(open_item, { features: { status: { name: in_progress_name } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.dig('features', 'status', 'status', 'name')).to eq(in_progress_name)
            expect(current_status_name(open_item)).to eq(in_progress_name)
          end

          it 'sets the status for a name in a different case' do
            patch_status(open_item, { features: { status: { name: in_progress_name.swapcase } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(current_status_name(open_item)).to eq(in_progress_name)
          end

          it 'sets the status for a name with surrounding spaces' do
            patch_status(open_item, { features: { status: { name: "  #{in_progress_name}  " } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(current_status_name(open_item)).to eq(in_progress_name)
          end

          it 'closes an open work item for a closed-category name' do
            patch_status(open_item, { features: { status: { name: closed_name } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(open_item.reload).to be_closed
            expect(current_status_name(open_item)).to eq(closed_name)
          end

          it 'reopens a closed work item for an open-category name' do
            patch_status(closed_item, { features: { status: { name: in_progress_name } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(closed_item.reload).to be_open
            expect(current_status_name(closed_item)).to eq(in_progress_name)
          end

          it 'returns 422 with the valid names for an unknown name' do
            expect do
              patch_status(open_item, { features: { status: { name: 'Not a status' } } })
            end.not_to change { current_status_name(open_item) }

            expect(response).to have_gitlab_http_status(:unprocessable_entity)
            expect(json_response['message'])
              .to start_with("Status 'Not a status' is not valid for this work item type.")
            expect(valid_names_in_message).to match_array(valid_names)
          end

          it 'does not change the status for a user without permission to set metadata' do
            guest_item = create(:work_item, :issue, project: open_item.project, author: guest)

            expect do
              patch_status(guest_item, { features: { status: { name: in_progress_name } } }, as: guest)
            end.not_to change { current_status_name(guest_item) }

            expect(response).to have_gitlab_http_status(:ok)
          end

          it 'returns 400 for state_event close with an open-category name' do
            expect do
              patch_status(open_item, { state_event: 'close', features: { status: { name: in_progress_name } } })
            end.to not_change { open_item.reload.state }.and not_change { current_status_name(open_item) }

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to eq('State event and status widget cannot be changed at the same time')
          end

          it 'returns 400 for state_event reopen with a closed-category name' do
            expect do
              patch_status(closed_item, { state_event: 'reopen', features: { status: { name: closed_name } } })
            end.to not_change { closed_item.reload.state }.and not_change { current_status_name(closed_item) }

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to eq('State event and status widget cannot be changed at the same time')
          end

          it 'closes the work item for state_event with a null status_id' do
            patch_status(open_item, { state_event: 'close', features: { status: { status_id: nil } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(open_item.reload).to be_closed
          end
        end

        context 'when the namespace uses system-defined statuses' do
          let_it_be(:open_item) { create(:work_item, :issue, project: project) }
          let_it_be(:closed_item) { create(:work_item, :issue, :closed, project: project) }

          let(:in_progress_name) { 'In progress' }
          let(:closed_name) { "Won't do" }
          let(:valid_names) { ['To do', 'In progress', 'Done', "Won't do", 'Duplicate'] }

          it_behaves_like 'setting a status by name'

          where(:name) { ['', '   ', nil] }

          with_them do
            it 'returns 400 for a blank name' do
              expect do
                patch_status(open_item, { features: { status: { name: name } } })
              end.not_to change { current_status_name(open_item) }

              expect(response).to have_gitlab_http_status(:bad_request)
              expect(json_response['error']).to eq('features[status][name] is empty')
            end
          end

          it 'returns 400 when status_id and name are both sent' do
            patch_status(open_item, { features: { status: { status_id: 2, name: in_progress_name } } })

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error'])
              .to eq('features[status][status_id], features[status][name] are mutually exclusive')
          end

          it 'returns 400 for a name that is not a string' do
            patch_status(open_item, { features: { status: { name: [in_progress_name] } } })

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error']).to eq('features[status][name] is invalid')
          end

          it 'returns 400 for a null state_event with a name' do
            patch_status(open_item, { state_event: nil, features: { status: { name: in_progress_name } } })

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to eq('State event and status widget cannot be changed at the same time')
          end

          it 'returns 400 for a work item type without status' do
            incident = create(:work_item, :incident, project: project)

            patch_status(incident, { features: { status: { name: in_progress_name } } })

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error']).to eq('Following features are not supported by Incident type: status')
          end

          it 'returns 400 for a work item type without status with a state_event' do
            incident = create(:work_item, :incident, project: project)

            expect do
              patch_status(incident, { state_event: 'close', features: { status: { name: in_progress_name } } })
            end.not_to change { incident.reload.state }

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error']).to eq('Following features are not supported by Incident type: status')
          end
        end

        context 'when the namespace uses custom statuses with two lifecycles' do
          let_it_be(:open_item) { create(:work_item, :issue, project: custom_project) }
          let_it_be(:closed_item) { create(:work_item, :issue, :closed, project: custom_project) }

          let!(:issue_lifecycle) { create(:work_item_custom_lifecycle, :for_issues, namespace: custom_group) }
          let!(:task_lifecycle) { create(:work_item_custom_lifecycle, :for_tasks, namespace: custom_group) }
          let!(:in_progress_status) do
            create(:work_item_custom_status, :in_progress, namespace: custom_group).tap do |status|
              create(:work_item_custom_lifecycle_status, lifecycle: issue_lifecycle, status: status)
            end
          end

          let(:in_progress_name) { in_progress_status.name }
          let(:closed_name) { issue_lifecycle.default_closed_status.name }
          let(:valid_names) { issue_lifecycle.reload.statuses.map(&:name) }

          it_behaves_like 'setting a status by name'

          it 'returns 422 with the valid names for a name from another lifecycle' do
            other_name = task_lifecycle.default_open_status.name

            expect do
              patch_status(open_item, { features: { status: { name: other_name } } })
            end.not_to change { current_status_name(open_item) }

            expect(response).to have_gitlab_http_status(:unprocessable_entity)
            expect(json_response['message'])
              .to start_with("Status '#{other_name}' is not valid for this work item type.")
            expect(valid_names_in_message).to match_array(valid_names)
            expect(valid_names_in_message).not_to include(other_name)
          end

          it 'sets a status from the work item type lifecycle for a task' do
            task = create(:work_item, :task, project: custom_project)
            task_status_name = task_lifecycle.default_closed_status.name

            patch_status(task, { features: { status: { name: task_status_name } } })

            expect(response).to have_gitlab_http_status(:ok)
            expect(current_status_name(task)).to eq(task_status_name)
          end
        end
      end
    end

    context 'with custom_fields feature' do
      before do
        stub_licensed_features(custom_fields: true)
      end

      it 'updates a custom field value' do
        task_type = build(:work_item_system_defined_type, :task)
        custom_field = create(:custom_field, :number, namespace: group)
        create(:work_item_type_custom_field, custom_field: custom_field, work_item_type: task_type)

        patch api(api_request_path, user), params: {
          features: {
            custom_fields: [
              { custom_field_id: custom_field.id, number_value: 99 }
            ]
          }
        }

        expect(response).to have_gitlab_http_status(:ok)
        value = WorkItems::NumberFieldValue.for_field_and_work_item(custom_field.id, work_item.id).first
        expect(value&.value.to_i).to eq(99)
      end

      it 'rejects requests with more than the maximum number of custom_fields' do
        patch api(api_request_path, user), params: {
          features: {
            custom_fields: Array.new(31) { |i| { custom_field_id: i + 1, number_value: 1 } }
          }
        }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('custom_fields')
      end

      it 'rejects requests with more than the maximum number of selected_option_ids' do
        patch api(api_request_path, user), params: {
          features: {
            custom_fields: [
              { custom_field_id: 1, selected_option_ids: (1..31).to_a }
            ]
          }
        }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('selected_option_ids')
      end
    end

    context 'with agent_plan feature' do
      let_it_be(:issue_work_item) { create(:work_item, :issue, project: project) }
      let(:api_request_path) { "/projects/#{project.id}/-/work_items/#{issue_work_item.iid}" }

      before do
        stub_feature_flags(work_item_rest_api: user, workplan: true)
        stub_licensed_features(ai_workflows: true)
      end

      it 'sets the agent plan content' do
        patch api(api_request_path, user), params: {
          features: { agent_plan: { content: 'Do the thing.' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(issue_work_item.reload.agent_plan.content).to eq('Do the thing.')
        expect(json_response.dig('features', 'agent_plan'))
          .to include('ai_planning_enabled' => true, 'has_content' => true)
      end

      it 'updates existing agent plan content' do
        create(:work_item_agent_plan, work_item: issue_work_item, content: 'Old content')

        patch api(api_request_path, user), params: {
          features: { agent_plan: { content: 'New content' } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(issue_work_item.reload.agent_plan.content).to eq('New content')
      end

      it 'returns bad request when the content exceeds the maximum length', :aggregate_failures do
        patch api(api_request_path, user), params: {
          features: { agent_plan: { content: 'a' * (::WorkItems::AgentPlan::CONTENT_LENGTH_MAX + 1) } }
        }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to include('features[agent_plan][content] must be less than')
        expect(issue_work_item.reload.agent_plan).to be_nil
      end

      context 'with readiness score' do
        let(:params) do
          { features: { agent_plan: { content: 'Plan', readiness_score: 65, readiness_score_feedback: 'Solid.' } } }
        end

        it 'sets the readiness score and feedback' do
          patch api(api_request_path, user), params: params

          expect(response).to have_gitlab_http_status(:ok)
          expect(issue_work_item.reload.agent_plan).to have_attributes(
            readiness_score: 65, readiness_score_feedback: 'Solid.'
          )
        end

        context 'when the project is in a subgroup' do
          let_it_be(:subgroup) { create(:group, :private, parent: group) }
          let_it_be(:subgroup_project) { create(:project, :private, group: subgroup) }
          let_it_be(:subgroup_work_item) { create(:work_item, :issue, project: subgroup_project) }
          let(:api_request_path) { "/projects/#{subgroup_project.id}/-/work_items/#{subgroup_work_item.iid}" }

          it 'accepts the score when workplan is enabled only for the root group', :aggregate_failures do
            stub_feature_flags(work_item_rest_api: user, workplan: group)

            patch api(api_request_path, user), params: params

            expect(response).to have_gitlab_http_status(:ok)
            expect(subgroup_work_item.reload.agent_plan).to have_attributes(
              readiness_score: 65, readiness_score_feedback: 'Solid.'
            )
          end

          context 'when workplan is enabled only for a non-root actor' do
            where(:actor_name) { %i[subgroup subgroup_project user] }

            with_them do
              it 'ignores the agent plan feature and does not persist it', :aggregate_failures do
                stub_feature_flags(work_item_rest_api: user, workplan: public_send(actor_name))

                patch api(api_request_path, user), params: params

                expect(response).to have_gitlab_http_status(:ok)
                expect(subgroup_work_item.reload.agent_plan).to be_nil
              end
            end
          end
        end

        context 'when workplan is disabled' do
          before do
            stub_feature_flags(work_item_rest_api: user, workplan: false)
          end

          it 'silently ignores the agent plan feature and does not persist it', :aggregate_failures do
            patch api(api_request_path, user), params: params

            expect(response).to have_gitlab_http_status(:ok)
            expect(issue_work_item.reload.agent_plan).to be_nil
          end
        end
      end

      context 'when the ai_workflows license is disabled' do
        before do
          stub_licensed_features(ai_workflows: false)
        end

        it 'silently ignores the agent plan feature and succeeds' do
          patch api(api_request_path, user), params: {
            features: { agent_plan: { content: 'Do the thing.' } }
          }

          expect(response).to have_gitlab_http_status(:ok)
          expect(issue_work_item.reload.agent_plan).to be_nil
        end
      end
    end

    context 'when authenticated with a token that has the ai_workflows scope' do
      let_it_be(:ai_label) { create(:label, project: project) }

      let(:oauth_token) do
        create(:oauth_access_token, user: user, scopes: [:api, :ai_workflows])
      end

      it 'forbids a blocked quick action and leaves the work item unchanged' do
        patch api(api_request_path, oauth_access_token: oauth_token), params: {
          features: { description: { description: '/close' } }
        }

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to include('Quick actions close cannot be used with AI workflows')
        expect(work_item.reload.state).to eq('opened')
      end

      it 'allows a permitted quick action' do
        patch api(api_request_path, oauth_access_token: oauth_token), params: {
          features: { description: { description: "/label ~#{ai_label.name}" } }
        }

        expect(response).to have_gitlab_http_status(:ok)
        expect(work_item.reload.labels).to include(ai_label)
      end
    end
  end

  describe 'PATCH /groups/:id/-/work_items/:work_item_iid' do
    let_it_be(:group_work_item) { create(:work_item, :epic, namespace: group) }
    let(:api_request_path) { "/groups/#{group.id}/-/work_items/#{group_work_item.iid}" }

    before do
      stub_licensed_features(epics: true)
    end

    it 'updates the work item' do
      patch api(api_request_path, user), params: { title: 'Updated title' }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['title']).to eq('Updated title')
      expect(group_work_item.reload.title).to eq('Updated title')
    end

    it_behaves_like 'authorizing granular token permissions', :update_work_item do
      let(:boundary_object) { group }
      let(:request) do
        patch api(api_request_path, personal_access_token: pat), params: { title: 'Updated title' }
      end
    end
  end
end
