# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creation of a new commit', feature_category: :source_code_management do
  include GraphqlHelpers
  include ProjectForksHelper
  include WorkhorseHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, :public, :repository) }

  let(:input) { { project_path: project.full_path, branch: branch, message: message, actions: actions } }
  let(:branch) { 'master' }
  let(:message) { 'Commit message' }
  let(:file_path) { "NEW_FILE_#{SecureRandom.hex(4)}.md" }
  let(:actions) do
    [
      {
        action: 'CREATE',
        filePath: file_path,
        content: 'Hello'
      }
    ]
  end

  let(:mutation) { graphql_mutation(:commit_create, input) }
  let(:mutation_response) { graphql_mutation_response(:commit_create) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :push_code do
    let(:user) { create(:user, developer_of: project) }
    let(:boundary_object) { project }
    let(:mutation) { graphql_mutation(:commit_create, input, 'errors') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  shared_examples 'a commit is successful' do
    it 'creates a new commit' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)

      expect(mutation_response['commit']).to include(
        'title' => message
      )
    end
  end

  context 'the user is not allowed to create a commit' do
    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'when user has permissions to create a commit' do
    before do
      project.add_developer(current_user)
    end

    it_behaves_like 'a commit is successful'

    context 'when branch is not correct' do
      let(:branch) { 'unknown' }

      it_behaves_like 'a mutation that returns errors in the response',
        errors: ['You can only create or edit files when you are on a branch']
    end

    context 'when branch is new, and a start_branch is defined' do
      let(:input) { { project_path: project.full_path, branch: branch, start_branch: start_branch, message: message, actions: actions } }
      let(:branch) { 'new-branch' }
      let(:start_branch) { 'master' }
      let(:actions) do
        [
          {
            action: 'CREATE',
            filePath: "ANOTHER_FILE_#{SecureRandom.hex(4)}.md",
            content: 'Bye'
          }
        ]
      end

      it_behaves_like 'a commit is successful'
    end

    context 'when branch is new, and a start_sha is defined' do
      let(:input) do
        { project_path: project.full_path, branch: branch, start_sha: start_sha, message: message, actions: actions }
      end

      let(:branch) { 'new-branch-from-sha' }
      let(:start_sha) { project.repository.commit('master~1').sha }

      it 'creates the commit on a branch starting from the sha', :aggregate_failures do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty

        new_commit = project.repository.commit(branch)
        expect(new_commit.parent_ids).to contain_exactly(start_sha)
      end

      context 'with a start_branch as well' do
        let(:input) { super().merge(start_branch: 'master') }

        it_behaves_like 'a mutation that returns top-level errors',
          errors: ['Only one of [startBranch, startSha] arguments is allowed at the same time.']
      end

      context 'with an unknown sha' do
        let(:start_sha) { 'a' * 40 }

        it_behaves_like 'a mutation that returns errors in the response',
          errors: ["Cannot find start_sha '#{'a' * 40}'"]
      end
    end

    context 'when start_project_path is defined' do
      let_it_be(:upstream) { create(:project, :public, :repository) }
      let_it_be(:forked_project) { fork_project(upstream, nil, repository: true) }

      # Only exists in the upstream repository, so the commit can only be built
      # from it when start_project actually reaches the commit service.
      let_it_be(:upstream_only_sha) do
        upstream.repository.create_file(
          upstream.first_owner, 'upstream-only.md', 'Upstream',
          message: 'Upstream only', branch_name: 'master'
        )
      end

      let(:input) do
        { project_path: forked_project.full_path, branch: branch, start_sha: start_sha,
          start_project_path: upstream.full_path, message: message, actions: actions }
      end

      let(:branch) { 'new-branch-from-upstream' }
      let(:start_sha) { upstream_only_sha }

      before_all do
        forked_project.add_developer(current_user)
      end

      it 'creates the commit starting from the upstream project', :aggregate_failures do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(forked_project.repository.commit(branch).parent_ids).to contain_exactly(upstream_only_sha)
      end

      context 'when the start project is not in the fork network' do
        let_it_be(:unrelated) { create(:project, :public) }

        let(:input) { super().merge(start_project_path: unrelated.full_path) }

        it 'returns the fork network error in the mutation response' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect(mutation_response['errors'])
            .to contain_exactly("Project is not included in the fork network for #{unrelated.full_name}")
        end
      end

      context 'when the start project cannot be read' do
        let_it_be(:private_upstream) { create(:project, :private, :repository) }
        let_it_be(:private_fork) { fork_project(private_upstream, nil, repository: true) }

        let(:input) do
          { project_path: private_fork.full_path, branch: 'new-branch-from-private-upstream',
            start_sha: private_fork.repository.commit('master').sha,
            start_project_path: private_upstream.full_path, message: message, actions: actions }
        end

        before_all do
          private_fork.add_developer(current_user)
        end

        it_behaves_like 'a mutation that returns top-level errors',
          errors: ['startProjectPath does not exist or you cannot read it.']
      end

      context 'when the start project does not exist' do
        let(:input) { super().merge(start_project_path: 'does/not-exist') }

        it_behaves_like 'a mutation that returns top-level errors',
          errors: ['startProjectPath does not exist or you cannot read it.']
      end
    end

    context 'when allow_empty is true' do
      let(:allow_empty) { true }

      context 'when actions argument is missing' do
        let(:input) { { project_path: project.full_path, branch: branch, message: message, allow_empty: allow_empty } }

        it_behaves_like 'a commit is successful'
      end

      context 'when actions is null' do
        let(:input) { { project_path: project.full_path, branch: branch, message: message, allow_empty: allow_empty, actions: nil } }

        it_behaves_like 'a commit is successful'
      end
    end

    context 'with a batch of actions where only some carry content' do
      let(:moved_path) { "MOVED_#{SecureRandom.hex(4)}.md" }
      let(:actions) do
        [
          { action: 'CREATE', filePath: file_path, content: 'Hello' },
          { action: 'DELETE', filePath: 'CONTRIBUTING.md' },
          { action: 'MOVE', previousPath: 'MAINTENANCE.md', filePath: moved_path }
        ]
      end

      it 'echoes nil for multi actions without content, without a top-level error', :aggregate_failures do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(mutation_response['content']).to be_nil
      end
    end

    context 'when actions argument is missing' do
      context 'when allow_empty is missing' do
        let(:input) { { project_path: project.full_path, branch: branch, message: message } }

        it_behaves_like 'a mutation that returns top-level errors',
          errors: ['Provide at least one action, or set allowEmpty to true.']
      end

      context 'when allow_empty is null' do
        let(:input) { { project_path: project.full_path, branch: branch, message: message, allow_empty: nil } }

        it_behaves_like 'a mutation that returns top-level errors',
          errors: ['Provide at least one action, or set allowEmpty to true.']
      end
    end

    context 'when actions is null and allow_empty is null' do
      let(:input) { { project_path: project.full_path, branch: branch, message: message } }

      it_behaves_like 'a mutation that returns top-level errors',
        errors: ['Provide at least one action, or set allowEmpty to true.']
    end

    context 'when using contentFile' do
      let(:file_contents) { 'Uploaded content' }
      let(:content_file) do
        Tempfile.new.tap { |f| f.binmode && f.write(file_contents) && f.rewind }
      end

      let(:upload) { Rack::Test::UploadedFile.new(content_file.path, 'text/plain') }
      let(:actions) do
        [
          {
            action: 'CREATE',
            filePath: file_path,
            contentFile: upload
          }
        ]
      end

      after do
        content_file.close
        content_file.unlink
      end

      it 'creates a new commit with the uploaded file content, without echoing it', :aggregate_failures do
        post_graphql_mutation_with_uploads(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil
        expect(mutation_response['commit']).to include('title' => message)
        expect(mutation_response['content']).to be_nil

        blob = project.repository.blob_at(mutation_response['commit']['sha'], file_path)
        expect(blob.data).to eq(file_contents)
      end

      context 'with binary content' do
        let(:file_contents) { "\x00\x01\x02binary\xff".b }

        it 'stores the raw bytes, without echoing them', :aggregate_failures do
          post_graphql_mutation_with_uploads(mutation, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(graphql_errors).to be_nil
          expect(mutation_response['content']).to be_nil

          blob = project.repository.blob_at(mutation_response['commit']['sha'], file_path)
          expect(blob.data.b).to eq(file_contents)
        end
      end

      context 'with a batch that also has an action without content' do
        let(:actions) do
          [
            { action: 'CREATE', filePath: file_path, contentFile: upload },
            { action: 'DELETE', filePath: 'LICENSE' }
          ]
        end

        it 'returns no content and no top-level error', :aggregate_failures do
          post_graphql_mutation_with_uploads(mutation, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(mutation_response['commit']).to include('title' => message)
          expect(mutation_response['content']).to be_nil
        end
      end

      context 'when one upload is mapped to several actions' do
        let(:other_file_path) { "OTHER_#{file_path}" }
        let(:actions) do
          [
            { action: 'CREATE', filePath: file_path, contentFile: nil },
            { action: 'CREATE', filePath: other_file_path, contentFile: nil }
          ]
        end

        it 'commits the uploaded content for each action', :aggregate_failures do
          input_name = mutation.variables.each_key.first
          upload_paths = [0, 1].map { |index| "variables.#{input_name}.actions.#{index}.contentFile" }
          params = {
            operations: { 'query' => mutation.query, 'variables' => mutation.variables }.to_json,
            map: { '1' => upload_paths }.to_json,
            '1' => upload
          }

          workhorse_post_with_file(api('/', current_user, version: 'graphql'), params: params, file_key: '1')

          expect(graphql_errors).to be_nil

          sha = mutation_response['commit']['sha']
          expect(project.repository.blob_at(sha, file_path).data).to eq(file_contents)
          expect(project.repository.blob_at(sha, other_file_path).data).to eq(file_contents)
        end
      end

      context 'when both content and contentFile are provided' do
        let(:actions) do
          [
            {
              action: 'CREATE',
              filePath: file_path,
              content: 'Hello',
              contentFile: upload
            }
          ]
        end

        it 'returns a mutually exclusive argument error' do
          post_graphql_mutation_with_uploads(mutation, current_user: current_user)

          expect(graphql_errors).to include(
            a_hash_including(
              'message' => 'Only one of [content, contentFile] arguments is allowed at the same time.'
            )
          )
        end
      end

      context 'when both contentFile and encoding are provided' do
        let(:actions) do
          [
            {
              action: 'CREATE',
              filePath: file_path,
              contentFile: upload,
              encoding: 'BASE64'
            }
          ]
        end

        it 'returns a mutually exclusive argument error' do
          post_graphql_mutation_with_uploads(mutation, current_user: current_user)

          expect(graphql_errors).to include(
            a_hash_including(
              'message' => 'Only one of [contentFile, encoding] arguments is allowed at the same time.'
            )
          )
        end
      end

      context 'when limiting the total size of uploads', :clean_gitlab_redis_rate_limiting do
        let(:throttle_args) do
          [anything, current_user, :user_large_commit_request, { scope: { user: current_user } }]
        end

        context 'when the total size is above the rate limited threshold' do
          before do
            stub_const('Repositories::CommitsUploader::MAX_RATE_LIMITED_REQUEST_SIZE', 1.byte)
          end

          it 'applies the rate limit' do
            # Calls the real limiter so that an invalid scope fails the example.
            expect(::Gitlab::ApplicationRateLimiter)
              .to receive(:throttled_request?).with(*throttle_args).and_call_original

            post_graphql_mutation_with_uploads(mutation, current_user: current_user)

            expect(mutation_response['commit']).to include('title' => message)
          end

          it 'returns a top-level error when throttled' do
            expect(::Gitlab::ApplicationRateLimiter)
              .to receive(:throttled_request?).with(*throttle_args).and_return(true)
            expect(::Files::MultiService).not_to receive(:new)

            post_graphql_mutation_with_uploads(mutation, current_user: current_user)

            expect(graphql_errors).to include(
              a_hash_including(
                'message' => 'This endpoint has been requested too many times. Try again later.'
              )
            )
          end
        end

        context 'when the total size is above the maximum request size' do
          before do
            allow(::Repositories::CommitsUploader).to receive(:max_request_size).and_return(1)
          end

          it 'rejects the request before committing' do
            expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
            expect(::Files::MultiService).not_to receive(:new)

            post_graphql_mutation_with_uploads(mutation, current_user: current_user)

            expect(graphql_errors).to include(
              a_hash_including(
                'message' => 'total contentFile size is too long (16 B). The maximum size is 1 B.'
              )
            )
          end
        end

        it 'does not apply the rate limit when the total size is below the threshold' do
          expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)

          post_graphql_mutation_with_uploads(mutation, current_user: current_user)

          expect(mutation_response['commit']).to include('title' => message)
        end

        context 'with multiple uploads that individually stay below the threshold' do
          let(:other_content_file) do
            Tempfile.new.tap { |f| f.binmode && f.write(file_contents) && f.rewind }
          end

          let(:other_upload) { Rack::Test::UploadedFile.new(other_content_file.path, 'text/plain') }
          let(:actions) do
            [
              { action: 'CREATE', filePath: file_path, contentFile: upload },
              { action: 'CREATE', filePath: "OTHER_#{file_path}", contentFile: other_upload }
            ]
          end

          before do
            stub_const(
              'Repositories::CommitsUploader::MAX_RATE_LIMITED_REQUEST_SIZE',
              file_contents.bytesize + 1
            )
          end

          after do
            other_content_file.close
            other_content_file.unlink
          end

          it 'applies the rate limit to the combined size' do
            expect(::Gitlab::ApplicationRateLimiter)
              .to receive(:throttled_request?).with(*throttle_args).and_return(true)

            # post_graphql_mutation_with_uploads only sends the first file as a Workhorse upload.
            workhorse_request_with_multiple_files(
              :post, api('/', current_user, version: 'graphql'),
              file_keys: %w[1 2],
              params: mutation_to_apollo_uploads_param(mutation, files: file_paths_in_mutation(mutation)),
              env: { 'CONTENT_TYPE' => 'multipart/form-data' },
              send_rewritten_field: true
            )

            expect(graphql_errors).to include(
              a_hash_including(
                'message' => 'This endpoint has been requested too many times. Try again later.'
              )
            )
          end
        end
      end
    end
  end
end
