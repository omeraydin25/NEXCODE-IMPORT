# frozen_string_literal: true

require 'spec_helper'

# Kept in its own file: the shared example rewrites project feature access levels and builds CI job
# token scopes, which leaks into unrelated examples when it shares a file with other endpoint specs.
RSpec.describe 'Work item REST endpoints enforcing job token policies', feature_category: :portfolio_management do
  let_it_be(:project) { create(:project, :repository, :private) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:work_item) { create(:work_item, :issue, project: project) }

  # Only the routes whose legacy issues counterparts accept CI job tokens are enabled.
  describe 'GET list (project scope)' do
    let(:job_token_path) { ->(target) { "/projects/#{target.id}/-/work_items" } }

    it_behaves_like 'a work item endpoint enforcing job token policies'

    context 'when the request sends a project_id for a project outside the allowlist' do
      # The pipeline user can read this project, so only the job token allowlist should keep it out.
      let_it_be(:readable_project_outside_allowlist) { create(:project, :private, developers: user) }
      let_it_be(:work_item_outside_allowlist) do
        create(:work_item, :issue, project: readable_project_outside_allowlist)
      end

      let(:job_from_allowlisted_project) { create(:ci_build, :running, user: user) }

      before do
        # Lets the job's project read `project` only, as an allowlist entry does in production.
        create(:ci_job_token_project_scope_link, source_project: project,
          target_project: job_from_allowlisted_project.project, direction: :inbound,
          job_token_policies: [:read_work_items])
      end

      it 'lists only the work items of the project in the path', :aggregate_failures do
        get api("/projects/#{project.id}/-/work_items"),
          params: { job_token: job_from_allowlisted_project.token, project_id: readable_project_outside_allowlist.id }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('id')).to contain_exactly(work_item.id)
        expect(json_response.pluck('id')).not_to include(work_item_outside_allowlist.id)
      end
    end
  end

  describe 'GET show (project scope)' do
    let(:job_token_path) { ->(target) { "/projects/#{target.id}/-/work_items/#{work_item.iid}" } }

    it_behaves_like 'a work item endpoint enforcing job token policies'
  end

  # The address embeds the pipeline user's incoming email token, a user-wide secret a CI job must not obtain.
  describe 'create_note_email' do
    let(:job_in_project) { create(:ci_build, :running, project: project, user: user) }

    # The address only renders when incoming email is enabled with a %{key} placeholder;
    # without this, every example would get nil and the negative ones would pass without the fix.
    before do
      stub_incoming_email_setting(enabled: true, address: 'incoming+%{key}@example.com')
    end

    {
      'GET list' => ->(project, _work_item) { "/projects/#{project.id}/-/work_items" },
      'GET show' => ->(project, work_item) { "/projects/#{project.id}/-/work_items/#{work_item.iid}" }
    }.each do |route_name, path_for|
      context "on #{route_name}" do
        let(:route_path) { path_for.call(project, work_item) }

        def create_note_email_from(json_response)
          Array.wrap(json_response).first['create_note_email']
        end

        it 'renders the address for an api-scoped token' do
          get api(route_path, user), params: { fields: 'id,create_note_email' }

          expect(response).to have_gitlab_http_status(:ok)
          expect(create_note_email_from(json_response)).to include(user.incoming_email_token)
        end

        # Each transport is resolved by different code in Gitlab::Auth::AuthFinders.
        {
          'the job_token parameter' => ->(token) { { params: { job_token: token } } },
          'the JOB-TOKEN header' => ->(token) { { headers: { 'JOB-TOKEN' => token } } },
          'a Bearer authorization header' => ->(token) { { headers: { 'Authorization' => "Bearer #{token}" } } },
          'the token parameter' => ->(token) { { params: { token: token } } },
          'the access_token parameter' => ->(token) { { params: { access_token: token } } },
          'the bearer_token parameter' => ->(token) { { params: { bearer_token: token } } }
        }.each do |transport_name, request_options_for|
          it "does not render the address for a CI job token sent in #{transport_name}", :aggregate_failures do
            request_options = request_options_for.call(job_in_project.token)
            request_params = request_options.fetch(:params, {}).merge(fields: 'id,create_note_email')

            get api(route_path), params: request_params, headers: request_options.fetch(:headers, {})

            expect(response).to have_gitlab_http_status(:ok)
            expect(create_note_email_from(json_response)).to be_nil
            expect(response.body).not_to include(user.incoming_email_token)
          end
        end
      end
    end
  end
end
