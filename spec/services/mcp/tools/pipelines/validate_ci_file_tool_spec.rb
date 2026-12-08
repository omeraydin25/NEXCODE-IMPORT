# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Pipelines::ValidateCiFileTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, :repository) }

  let(:valid_content) { YAML.dump(test: { script: 'echo test' }) }
  let(:params) { { project_id: project.full_path, content: valid_content } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before_all do
    project.add_developer(user)
  end

  describe 'versioning' do
    it 'registers version 0.1.0' do
      expect(tool.version).to eq(Mcp::Tools::Concerns::Constants::VERSIONS[:v0_1_0])
    end

    it 'has the ciLint operation name' do
      expect(tool.operation_name).to eq('ciLint')
    end
  end

  describe '#build_variables' do
    it 'resolves the project path from project_id and passes the content through', :aggregate_failures do
      variables = tool.build_variables

      expect(variables[:input][:projectPath]).to eq(project.full_path)
      expect(variables[:input][:content]).to eq(valid_content)
      expect(variables[:input]).not_to have_key(:ref)
    end

    context 'with url' do
      let(:params) { { url: project.web_url, content: valid_content } }

      it 'resolves the project path from the url' do
        expect(tool.build_variables[:input][:projectPath]).to eq(project.full_path)
      end
    end

    context 'with both url and project_id' do
      let(:params) { { url: project.web_url, project_id: project.full_path, content: valid_content } }

      it 'raises an error' do
        expect { tool.build_variables }.to raise_error(ArgumentError, 'Provide exactly one of: url or project_id')
      end
    end

    context 'with neither url nor project_id' do
      let(:params) { { content: valid_content } }

      it 'raises an error' do
        expect { tool.build_variables }.to raise_error(ArgumentError, 'Provide exactly one of: url or project_id')
      end
    end

    context 'with ref' do
      let(:params) { { project_id: project.full_path, content: valid_content, ref: 'master' } }

      it 'passes ref through' do
        expect(tool.build_variables[:input][:ref]).to eq('master')
      end
    end
  end

  describe '#process_result' do
    def process(result)
      allow(GitlabSchema).to receive(:execute).and_return(result)
      tool.execute
    end

    context 'when GraphQL returns top-level errors' do
      it 'returns the error response unchanged', :aggregate_failures do
        processed = process({ 'errors' => [{ 'message' => 'Something went wrong' }] })

        expect(processed[:isError]).to be(true)
        expect(processed[:content].first[:text]).to eq('Something went wrong')
      end
    end

    context 'when the mutation returns errors' do
      it 'returns a bad request error', :aggregate_failures do
        processed = process({ 'data' => { 'ciLint' => { 'config' => nil, 'errors' => ['Invalid ref'] } } })

        expect(processed[:isError]).to be(true)
        expect(processed[:content].first[:text]).to eq('Invalid ref')
        expect(Mcp::Tools::Base::Response.error_reason(processed)).to eq(:bad_request)
      end
    end

    context 'when the mutation returns no config' do
      it 'returns an error', :aggregate_failures do
        processed = process({ 'data' => { 'ciLint' => { 'config' => nil, 'errors' => [] } } })

        expect(processed[:isError]).to be(true)
        expect(processed[:content].first[:text]).to eq('Operation returned no data')
      end
    end

    context 'when the config is valid and has warnings' do
      it 'reports valid with the warnings', :aggregate_failures do
        config = { 'status' => 'VALID', 'errors' => [], 'warnings' => ['Job has no rules'] }
        processed = process({ 'data' => { 'ciLint' => { 'config' => config, 'errors' => [] } } })

        expect(processed[:isError]).to be(false)
        expect(processed[:structuredContent]).to eq(valid: true, errors: [], warnings: ['Job has no rules'])
      end
    end
  end

  describe '#execute' do
    context 'with a valid CI configuration' do
      it 'returns valid: true with no errors or warnings', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to eq(valid: true, errors: [], warnings: [])
      end
    end

    context 'with an invalid CI configuration' do
      let(:params) { { project_id: project.full_path, content: YAML.dump(test: { script: 1 }) } }

      it 'returns valid: false with the lint errors', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent][:valid]).to be(false)
        expect(result[:structuredContent][:errors]).not_to be_empty
        expect(result[:structuredContent][:warnings]).to eq([])
      end
    end

    context 'when the project does not exist' do
      let(:params) { { project_id: non_existing_record_id.to_s, content: valid_content } }

      it 'raises before executing GraphQL' do
        expect { tool.execute }.to raise_error(StandardError, /not found or inaccessible/)
      end
    end

    context 'when the user can read the project but cannot create pipelines' do
      let_it_be(:reporter) { create(:user, reporter_of: project) }

      let(:tool) { described_class.new(current_user: reporter, params: params, access_token: nil) }

      it 'reports unauthorized with the GraphQL access error', :aggregate_failures do
        result = tool.execute

        expect(result[:content].first[:text])
          .to eq(::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
        expect(::Mcp::Tools::Base::Response.error_reason(result)).to eq(:unauthorized)
      end
    end
  end
end
