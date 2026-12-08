# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::UserMemory::GetUserMemoryService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, :private, developers: user) }
  let_it_be(:subgroup) { create(:group, :private, parent: group) }
  let_it_be(:project) { create(:project, :private, group: subgroup) }
  let_it_be(:user_project) { create(:project, :private, namespace: user.namespace) }

  let(:service) { described_class.new(name: 'get_user_memory') }
  let(:access_token) { build_stubbed(:personal_access_token, user: user) }

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    service.set_cred(current_user: user, access_token: access_token)
  end

  def execute(arguments = {})
    service.execute(params: { name: 'get_user_memory', arguments: arguments })
  end

  def error_text(result)
    result[:content].first[:text]
  end

  def version_of(content)
    Digest::SHA256.hexdigest(content.to_s)
  end

  describe 'class configuration' do
    it 'is registered as an EE custom tool' do
      expect(::EE::Mcp::Tools::Manager::EE_CUSTOM_TOOLS).to include('get_user_memory' => described_class)
    end

    it 'declares read-only annotations' do
      expect(service.annotations).to eq(
        title: 'Get user memory', readOnlyHint: true, idempotentHint: true, openWorldHint: false
      )
    end

    it 'belongs to the duo_agent_platform toolset' do
      expect(service.toolset).to eq(:duo_agent_platform)
    end

    it 'locks the full input schema for version 0.1.0' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq({
        type: 'object',
        required: [],
        properties: {
          project_id: {
            type: 'string', description: 'ID or full path of the project. Required if group_id is not provided.'
          },
          group_id: {
            type: 'string', description: 'ID or full path of the group. Required if project_id is not provided.'
          }
        }
      })
    end
  end

  describe '#governed_containers' do
    it 'governs the call by the project or group in its arguments', :aggregate_failures do
      expect(service.governed_containers(project_id: project.full_path).containers).to eq([project])
      expect(service.governed_containers(group_id: subgroup.full_path).containers).to eq([subgroup])
    end
  end

  describe 'granular token authorization' do
    let(:current_user) { user }
    let(:boundary_resource) { :user }
    let(:tool_params) do
      { name: 'get_user_memory', arguments: { group_id: group.full_path } }
    end

    it_behaves_like 'an MCP custom tool authorizing granular tokens', :read_ai_user_memory
  end

  describe '#available?', :request_store do
    before do
      allow(service).to receive(:duo_agent_platform_available?).and_return(true)
    end

    it { expect(service.available?(user)).to be(true) }

    it 'is unavailable without a user' do
      expect(service.available?(nil)).to be(false)
    end

    it 'is unavailable when the feature flag is disabled' do
      stub_feature_flags(duo_user_memory: false)

      expect(service.available?(user)).to be(false)
    end
  end

  describe '#execute' do
    context 'when memory is saved for the top-level group' do
      before_all do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'Use ~backend label')
        create(:namespace_ai_user_memory, namespace: group, content: 'Another user')
      end

      it 'returns the content and its version for a group_id' do
        result = execute(group_id: group.full_path)

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to eq(
          content: 'Use ~backend label', version: version_of('Use ~backend label')
        )
      end

      it 'resolves a subgroup to its top-level group' do
        result = execute(group_id: subgroup.full_path)

        expect(result[:structuredContent][:content]).to eq('Use ~backend label')
      end

      it 'resolves a project_id to its top-level group' do
        result = execute(project_id: project.full_path)

        expect(result[:structuredContent][:content]).to eq('Use ~backend label')
      end
    end

    context 'when no memory is saved' do
      it 'returns null content with the version of empty memory' do
        result = execute(group_id: group.full_path)

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to eq(content: nil, version: version_of(''))
      end
    end

    context 'when the scope is invalid' do
      it 'requires a scope argument' do
        result = execute

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:bad_request)
        expect(error_text(result)).to include('Provide exactly one of')
      end

      it 'rejects more than one scope argument' do
        result = execute(group_id: group.full_path, project_id: project.full_path)

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('Provide exactly one of')
      end

      it 'does not reveal a private group the user cannot see' do
        result = execute(group_id: create(:group, :private).full_path)

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('not found or inaccessible')
      end
    end

    context 'when user memory is not available for the scope' do
      let_it_be(:public_group) { create(:group, :public) }

      before_all do
        create(:namespace_ai_user_memory, user: user, namespace: public_group, content: 'Stale memory')
      end

      it 'explains why for a public group the user has not joined', :aggregate_failures do
        result = execute(group_id: public_group.full_path)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
      end

      it 'explains why for a personal project' do
        result = execute(project_id: user_project.full_path)

        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
      end

      it 'uses the self-managed message on GitLab Self-Managed' do
        stub_saas_features(gitlab_com_subscriptions: false)

        result = execute(project_id: user_project.full_path)

        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SELF_MANAGED_UNAVAILABLE_MESSAGE)
      end
    end

    context 'when the feature flag is disabled and the tool is called by name' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it 'returns the unavailable message', :aggregate_failures do
        result = execute(group_id: group.full_path)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
      end
    end

    context 'when the token is missing' do
      it 'returns an unauthorized error' do
        service.set_cred(current_user: user, access_token: nil)

        result = execute(group_id: group.full_path)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
      end
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        create(:organization_ai_user_memory, user: user, organization: group.organization, content: 'Org memory')
      end

      it 'returns the organization memory of the scope' do
        result = execute(group_id: group.full_path)

        expect(result[:structuredContent]).to eq(content: 'Org memory', version: version_of('Org memory'))
      end
    end
  end
end
