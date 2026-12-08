# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Releases, feature_category: :release_orchestration do
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:non_project_member) { create(:user) }
  let_it_be_with_reload(:project) do
    create(:project, :repository, :private,
      maintainers: maintainer, reporters: reporter, guests: guest, developers: developer)
  end

  let_it_be(:commit) { create(:commit, project: project) }

  before_all do
    project.repository.add_tag(maintainer, 'v0.1', commit.id)
    project.repository.add_tag(maintainer, 'v0.2', commit.id)
  end

  shared_context 'with a group-scoped project' do
    let(:project) { create(:project, :repository, group: group, creator: maintainer, maintainers: maintainer) }
    let(:group) { create(:group) }

    before do
      commit = create(:commit, project: project)
      project.repository.add_tag(maintainer, 'v0.1', commit.id)
    end
  end

  describe 'POST /projects/:id/releases' do
    let(:params) do
      {
        name: 'New release',
        tag_name: 'v0.1',
        description: 'Super nice release'
      }
    end

    context 'updates the AuditEvent' do
      subject(:audit_event_details) { AuditEventReader.last.details }

      it 'without milestone' do
        expect do
          post api("/projects/#{project.id}/releases", maintainer), params: params
        end.to change { AuditEventReader.count }.by(1)

        release = project.releases.last

        expect(audit_event_details).to include({
          custom_message: "Created release #{release.tag}",
          target_type: "Release",
          target_id: release.id,
          target_details: release.name
        })
      end

      context 'with milestone' do
        let_it_be(:milestone) { create(:milestone, project: project, title: 'v1.0') }

        it 'creates an audit event naming the release and its milestone' do
          expect do
            post api("/projects/#{project.id}/releases", maintainer), params: params.merge(milestones: ['v1.0'])
          end.to change { AuditEventReader.count }.by(1)

          release = project.releases.last

          expect(audit_event_details).to include({
            custom_message: "Created release #{release.tag} with Milestone #{milestone.title}",
            target_type: "Release",
            target_id: release.id,
            target_details: release.name
          })
        end
      end
    end

    context 'with a group milestone' do
      include_context 'with a group-scoped project'

      let(:group_milestone) { create(:milestone, group: group, title: 'g1') }

      before do
        stub_licensed_features(group_milestone_project_releases: true)
        params.merge!(milestone_params)
      end

      context 'successfully adds a group milestone' do
        let(:milestone_params) { { milestones: [group_milestone.title] } }

        it 'adds the milestone', :aggregate_failures do
          post api("/projects/#{project.id}/releases", maintainer), params: params

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['milestones'].map { |m| m['title'] }).to match_array(['g1'])
        end
      end

      context 'fails to add a group milestone if project does not belong to this group' do
        let(:milestone_params) { { milestones: ['abc1'] } }

        it 'returns a 400 error as milestone not found', :aggregate_failures do
          post api("/projects/#{project.id}/releases", maintainer), params: params

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq("Milestone(s) not found: abc1")
        end
      end

      context 'when valid group and project milestones are passed' do
        let(:project_milestone) { create(:milestone, project: project, title: 'v1.0') }
        let(:milestone_params) { { milestones: [group_milestone.title, project_milestone.title] } }

        it 'adds the milestone', :aggregate_failures do
          post api("/projects/#{project.id}/releases", maintainer), params: params

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['milestones'].map { |m| m['title'] }).to match_array(['g1', 'v1.0'])
        end
      end

      context 'with a supergroup milestone' do
        let(:group) { create(:group, parent: supergroup) }
        let(:supergroup) { create(:group) }
        let(:supergroup_milestone) { create(:milestone, group: supergroup, title: 'sg1') }
        let(:milestone_params) { params.merge({ milestones: [supergroup_milestone.title] }) }

        before do
          stub_licensed_features(group_milestone_project_releases: true)
          params.merge!(milestone_params)
        end

        it 'returns a 400 error as milestone not found', :aggregate_failures do
          post api("/projects/#{project.id}/releases", maintainer), params: params

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq("Milestone(s) not found: sg1")
        end
      end
    end
  end

  describe 'PUT /projects/:id/releases/:tag_name' do
    let(:params) { { description: 'Best release ever!' } }

    let!(:release) do
      create(
        :release,
        project: project,
        tag: 'v0.1',
        name: 'New release',
        released_at: '2018-03-01T22:00:00Z',
        description: 'Super nice release'
      )
    end

    it 'creates an AuditEvent when a release is updated' do
      params = { name: 'A new name', description: 'a new description' }

      expect do
        put api("/projects/#{project.id}/releases/v0.1", maintainer), params: params
      end.to change { AuditEventReader.count }.by(1)

      release = project.releases.last

      expect(AuditEventReader.last.details[:custom_message]).to eq("Updated release #{release.tag}")
    end

    shared_examples 'update with milestones' do
      it 'creates audit events for the release update and the milestone change' do
        expect do
          put api("/projects/#{project.id}/releases/v0.1", maintainer), params: params.to_json, headers: { 'CONTENT_TYPE' => 'application/json' }
        end.to change { AuditEventReader.count }.by(2)

        release = project.releases.last

        expect(AuditEventReader.first.details[:custom_message]).to eq("Updated release #{release.tag}")
        expect(AuditEventReader.second.details[:custom_message]).to eq(milestone_message)
      end
    end

    context 'with milestones' do
      context 'no existing milestones' do
        let_it_be(:milestone) { create(:milestone, project: project, title: 'v1.0') }

        context 'add single milestone' do
          let(:params) { { milestones: ['v1.0'] } }
          let(:milestone_message) { "Milestones associated with release changed to v1.0" }

          it_behaves_like 'update with milestones'
        end

        context 'add multiple milestones' do
          let_it_be(:milestone2) { create(:milestone, project: project, title: 'v2.0') }
          let(:params) { { milestones: ['v1.0', 'v2.0'] } }
          let(:milestone_message) { "Milestones associated with release changed to v1.0, v2.0" }

          it_behaves_like 'update with milestones'
        end
      end

      context 'existing milestone' do
        let_it_be(:existing_milestone) { create(:milestone, project: project, title: 'v0.1') }
        let_it_be(:milestone) { create(:milestone, project: project, title: 'v1.0') }

        before do
          release.milestones << existing_milestone
        end

        context 'add milestone' do
          let(:params) { { milestones: ['v0.1', 'v1.0'] } }
          let(:milestone_message) { "Milestones associated with release changed to v0.1, v1.0" }

          it_behaves_like 'update with milestones'
        end

        context 'replace milestone' do
          let(:params) { { milestones: ['v1.0'] } }
          let(:milestone_message) { "Milestones associated with release changed to v1.0" }

          it_behaves_like 'update with milestones'
        end

        context 'remove all milestones' do
          let(:params) { { milestones: [] } }
          let(:milestone_message) { "Milestones associated with release changed to [none]" }

          it_behaves_like 'update with milestones'
        end
      end
    end

    context 'with group milestones' do
      include_context 'with a group-scoped project'

      before do
        stub_licensed_features(group_milestone_project_releases: true)

        put api("/projects/#{project.id}/releases/v0.1", maintainer), params: params
      end

      context 'when a group milestone is passed' do
        let(:group_milestone) { create(:milestone, group: group, title: 'g1') }
        let(:params) { { milestones: [group_milestone.title] } }

        context 'when there is no project milestone' do
          it 'adds the group milestone', :aggregate_failures do
            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response['milestones'].map { |m| m['title'] }).to match_array([group_milestone.title])
          end
        end

        context 'when there is an existing project milestone' do
          let(:project_milestone) { create(:milestone, project: project, title: 'p1') }

          before do
            release.milestones << project_milestone
          end

          it 'replaces the project milestone with the group milestone', :aggregate_failures do
            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response['milestones'].map { |m| m['title'] }).to match_array([group_milestone.title])
          end
        end
      end
    end
  end

  describe 'POST /projects/:id/releases/:tag_name/evidence' do
    let(:tag_name) { 'v0.1' }
    let!(:release) do
      create(
        :release,
        project: project,
        tag: 'v0.1',
        name: 'New release',
        description: 'Super nice release'
      )
    end

    it_behaves_like 'enforcing job token policies', :admin_releases do
      let(:user) { maintainer }
      let(:request) do
        post(api("/projects/#{source_project.id}/releases/#{tag_name}/evidence"),
          params: { job_token: target_job.token })
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_release_evidence do
      let(:boundary_object) { project }
      let(:user) { maintainer }
      let(:request) do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", personal_access_token: pat)
      end
    end

    it 'accepts the request' do
      post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)

      expect(response).to have_gitlab_http_status(:accepted)
    end

    it 'accepts the request when using JOB-TOKEN auth' do
      job = create(:ci_build, :running, project: project, user: maintainer)

      post api("/projects/#{project.id}/releases/#{tag_name}/evidence"), params: { job_token: job.token }

      expect(response).to have_gitlab_http_status(:accepted)
    end

    it 'creates the Evidence', :sidekiq_inline do
      expect do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)
      end.to change { Releases::Evidence.count }.by(1)
    end

    it 'enqueues the evidence without looking up a pipeline' do
      expect(Releases::EvidencePipelineFinder).not_to receive(:new)
      expect(Releases::CreateEvidenceWorker).to receive(:perform_async).with(release.id)

      post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)
    end

    context 'when release_evidence_bounded_pipeline_lookup is disabled' do
      let!(:pipeline) { create(:ci_pipeline, project: project, sha: commit.id) }

      before do
        stub_feature_flags(release_evidence_bounded_pipeline_lookup: false)
      end

      it 'enqueues the evidence with the pipeline it looked up' do
        expect(Releases::CreateEvidenceWorker).to receive(:perform_async).with(release.id, pipeline)

        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)
      end
    end

    context 'when the evidence would exceed the size limit' do
      before do
        stub_application_setting(release_evidence_max_size_bytes: 1)
      end

      it 'returns a 422 that asks for an administrator, without queuing the evidence' do
        expect do
          post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)
        end.not_to change { Releases::CreateEvidenceWorker.jobs.size }

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['message']).to eq(Releases::EvidenceSizeLimit.new(release).error_message)
      end

      context 'when the release_evidence_size_limit feature flag is disabled' do
        before do
          stub_feature_flags(release_evidence_size_limit: false)
        end

        it 'accepts the request' do
          post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)

          expect(response).to have_gitlab_http_status(:accepted)
        end
      end
    end

    context 'with the release evidence collection limit', :clean_gitlab_redis_rate_limiting do
      let(:path) { "/projects/#{project.id}/releases/#{tag_name}/evidence" }

      before do
        stub_application_setting(release_evidence_collections_limit_per_user: 1)
      end

      it 'rate limits requests past the limit', :aggregate_failures do
        post api(path, maintainer)

        expect(response).to have_gitlab_http_status(:accepted)

        expect(Releases::CreateEvidenceWorker).not_to receive(:perform_async)

        post api(path, maintainer)

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(response.headers['RateLimit-Name']).to eq('release_evidence_collections_per_user')
      end

      it 'rate limits before looking up the release' do
        post api(path, maintainer)
        post api("/projects/#{project.id}/releases/v9.5.0/evidence", maintainer)

        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      context 'when rate_limit_release_evidence_collections_per_user is disabled' do
        before do
          stub_feature_flags(rate_limit_release_evidence_collections_per_user: false)
        end

        it 'does not rate limit' do
          2.times { post api(path, maintainer) }

          expect(response).to have_gitlab_http_status(:accepted)
        end
      end

      context 'when the limit is 0' do
        before do
          stub_application_setting(release_evidence_collections_limit_per_user: 0)
        end

        it 'does not rate limit' do
          2.times { post api(path, maintainer) }

          expect(response).to have_gitlab_http_status(:accepted)
        end
      end
    end

    context 'when tag_name is invalid' do
      let(:tag_name) { 'v9.5.0' }

      it 'returns a 404' do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", maintainer)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when user is a reporter' do
      it 'forbids the request' do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", reporter)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when user is a developer' do
      it 'accepts the request' do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", developer)

        expect(response).to have_gitlab_http_status(:accepted)
      end
    end

    context 'when user is not a project member' do
      it 'forbids the request' do
        post api("/projects/#{project.id}/releases/#{tag_name}/evidence", non_project_member)

        expect(response).to have_gitlab_http_status(:not_found)
      end

      context 'when project is public' do
        let(:project) { create(:project, :repository, :public) }

        it 'forbids the request' do
          post api("/projects/#{project.id}/releases/#{tag_name}/evidence", non_project_member)

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end
    end
  end

  describe 'DELETE /projects/:id/releases/:tag_name' do
    let!(:release) do
      create(
        :release,
        project: project,
        tag: 'v0.1',
        name: 'New release',
        description: 'Super nice release'
      )
    end

    it 'creates an AuditEvent when a release is deleted' do
      expect do
        delete api("/projects/#{project.id}/releases/v0.1", maintainer)
      end.to change { AuditEventReader.count }.by(1)

      expect(AuditEventReader.last.details).to include({
        author_name: maintainer.name,
        author_class: "User",
        target_id: release.id,
        target_type: "Release",
        target_details: release.name,
        custom_message: "Deleted release #{release.tag}"
      })
    end
  end
end
