# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Internal::Gitway, feature_category: :gitaly do
  include GitlabShellHelpers

  describe 'PUT /internal/gitway/uuid_backfill' do
    let_it_be(:project) { create(:project) }
    let_it_be_with_reload(:project_repository) do
      create(:project_repository, project: project, shard_name: project.repository_storage,
        disk_path: project.disk_path)
    end

    let(:uuid) { SecureRandom.uuid }
    let(:params) do
      { storage: project.repository_storage, relative_path: "#{project.disk_path}.git", uuid: uuid }
    end

    def put_uuid(params, headers: gitlab_shell_internal_api_request_header)
      put(api('/internal/gitway/uuid_backfill'), params: params, headers: headers)
    end

    it 'stores the uuid', :aggregate_failures do
      put_uuid(params)

      expect(response).to have_gitlab_http_status(:no_content)
      expect(project_repository.reload.repository_uuid).to eq(uuid)
    end

    it 'succeeds again for the uuid already stored' do
      put_uuid(params)
      put_uuid(params)

      expect(response).to have_gitlab_http_status(:no_content)
    end

    it 'refuses a different uuid and returns the stored one', :aggregate_failures do
      put_uuid(params)
      put_uuid(params.merge(uuid: SecureRandom.uuid))

      expect(response).to have_gitlab_http_status(:conflict)
      expect(json_response).to include('error' => 'uuid_mismatch', 'repository_uuid' => uuid)
      expect(project_repository.reload.repository_uuid).to eq(uuid)
    end

    it 'refuses a uuid another repository holds' do
      create(:snippet_repository, repository_uuid: uuid)

      put_uuid(params)

      expect(response).to have_gitlab_http_status(:conflict)
      expect(json_response).to eq('error' => 'uuid_taken', 'message' => 'The uuid belongs to another repository')
    end

    it 'refuses the nil uuid', :aggregate_failures do
      put_uuid(params.merge(uuid: '00000000-0000-0000-0000-000000000000'))

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(project_repository.reload.repository_uuid).to be_nil
    end

    it 'answers 422 for an error it does not know' do
      allow_next_instance_of(Repositories::SetUuidService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'Unexpected', reason: :other))
      end

      put_uuid(params)

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
    end

    it 'answers 404 for a repository Rails does not track' do
      put_uuid(params.merge(relative_path: '@hashed/00/00/unknown.git'))

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses a value that is not a uuid', :aggregate_failures do
      put_uuid(params.merge(uuid: 'not-a-uuid'))

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(project_repository.reload.repository_uuid).to be_nil
    end

    it 'refuses a request missing a parameter' do
      put_uuid(params.except(:relative_path))

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'refuses a blank storage or path', :aggregate_failures do
      put_uuid(params.merge(storage: ''))
      expect(response).to have_gitlab_http_status(:bad_request)

      put_uuid(params.merge(relative_path: ''))
      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'refuses a request without the gitlab-shell secret', :aggregate_failures do
      put_uuid(params, headers: {})

      expect(response).to have_gitlab_http_status(:unauthorized)
      expect(project_repository.reload.repository_uuid).to be_nil
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :gitway_repository_uuid do
      let(:current_user) { nil }

      def request
        put_uuid(params)
      end

      def request_with_second_scope
        put_uuid(params.merge(storage: 'another-storage'))
      end
    end

    # The shared example above stubs throttled?, so these run the real staged rule.
    context 'with the real per-storage rate limit', :freeze_time, :clean_gitlab_redis_rate_limiting do
      def use_rate_limit(times)
        times.times do
          Gitlab::ApplicationRateLimiter.throttled?(:gitway_repository_uuid, scope: { storage: params[:storage] })
        end
      end

      it 'refuses a request over the limit with 429', :aggregate_failures do
        use_rate_limit(600)

        put_uuid(params)

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(project_repository.reload.repository_uuid).to be_nil
      end

      context 'when gitway_repository_uuid_rate_limit is disabled' do
        before do
          stub_feature_flags(gitway_repository_uuid_rate_limit: false)
        end

        it 'only logs a request over the limit and stores the uuid', :aggregate_failures do
          use_rate_limit(600)

          put_uuid(params)

          expect(response).to have_gitlab_http_status(:no_content)
          expect(project_repository.reload.repository_uuid).to eq(uuid)
        end
      end
    end
  end
end
