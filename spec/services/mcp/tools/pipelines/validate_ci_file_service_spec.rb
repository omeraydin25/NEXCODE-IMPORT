# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Pipelines::ValidateCiFileService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, :repository) }

  let(:service) { described_class.new(name: 'validate_ci_file') }
  let(:request) { instance_double(ActionDispatch::Request, env: {}) }
  let(:valid_content) { YAML.dump(test: { script: 'echo test' }) }

  before_all do
    project.add_developer(user)
  end

  before do
    service.set_cred(current_user: user)
  end

  describe 'class configuration' do
    it 'registers version 0.1.0' do
      expect(described_class.available_versions).to include('0.1.0')
    end

    it 'is a read-only, idempotent tool that stays inside GitLab' do
      expect(service.annotations).to eq(
        { title: 'Validate CI file', readOnlyHint: true, idempotentHint: true, openWorldHint: false }
      )
    end

    it 'is registered under the ci toolset' do
      expect(service.toolset).to eq(:ci)
    end
  end

  describe '.tool_aliases' do
    it 'aliases the ci_linter tool it replaces' do
      expect(described_class.tool_aliases).to eq(['ci_linter'])
    end
  end

  describe '#input_schema' do
    it 'matches the expected contract' do
      expect(service.input_schema).to eq(
        {
          type: 'object',
          required: %w[content],
          additionalProperties: false,
          properties: {
            url: {
              type: 'string',
              description: 'GitLab URL of the project. Provide this, or project_id.'
            },
            project_id: {
              type: 'string',
              description: 'ID or full path of the project. Provide this, or url.'
            },
            content: {
              type: 'string',
              description: 'CI/CD YAML content to validate.'
            },
            ref: {
              type: 'string',
              description: 'Branch or tag used to resolve include: entries. ' \
                "Omit to use the project's default branch."
            }
          }
        }
      )
    end
  end

  describe '#perform_default' do
    let(:arguments) { { project_id: project.full_path, content: valid_content } }

    it 'delegates to perform_v0_1_0' do
      expect(service).to receive(:perform_v0_1_0).with(arguments)

      service.send(:perform_default, arguments)
    end
  end

  describe '#execute' do
    context 'with a valid CI configuration' do
      let(:params) { { arguments: { project_id: project.full_path, content: valid_content } } }

      it 'returns a valid result', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to eq(valid: true, errors: [], warnings: [])
      end
    end

    context 'with an invalid CI configuration' do
      let(:params) { { arguments: { project_id: project.full_path, content: YAML.dump(test: { script: 1 }) } } }

      it 'returns an invalid result with errors', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent][:valid]).to be(false)
        expect(result[:structuredContent][:errors]).not_to be_empty
      end
    end

    context 'without content' do
      let(:params) { { arguments: { project_id: project.full_path } } }

      it 'returns a validation error' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('content is missing')
      end
    end

    context 'with blank content' do
      let_it_be(:repo_project) do
        create(:project, :custom_repo, files: { '.gitlab-ci.yml' => YAML.dump(committed_job: { script: 1 }) })
      end

      let(:params) { { arguments: { project_id: repo_project.full_path, content: "\n" } } }

      before_all do
        repo_project.add_developer(user)
      end

      it 'returns an error instead of linting the committed config', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('content must not be blank')
      end
    end

    context 'when the project does not exist' do
      let(:params) { { arguments: { project_id: non_existing_record_id.to_s, content: valid_content } } }

      it 'returns the uniform not-found error', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('not found or inaccessible')
        expect(Mcp::Tools::Base::Response.error_reason(result)).to eq(:not_found)
      end
    end

    context 'when the user can read the project but cannot create pipelines' do
      let_it_be(:reporter) { create(:user, reporter_of: project) }

      let(:params) { { arguments: { project_id: project.full_path, content: valid_content } } }

      it 'reports unauthorized with the access error', :aggregate_failures do
        service.set_cred(current_user: reporter)

        result = service.execute(request: request, params: params)

        expect(result[:content].first[:text])
          .to eq(::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
        expect(Mcp::Tools::Base::Response.error_reason(result)).to eq(:unauthorized)
      end
    end

    context 'when current_user is not set' do
      let(:params) { { arguments: { project_id: project.full_path, content: valid_content } } }

      before do
        service.set_cred(current_user: nil)
      end

      it 'returns an error response' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('current_user is not set')
      end
    end
  end

  describe '#governed_containers' do
    it 'governs by the project named with project_id' do
      arguments = { project_id: project.full_path, content: 'test: {}' }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to contain_exactly(project)
    end
  end
end
