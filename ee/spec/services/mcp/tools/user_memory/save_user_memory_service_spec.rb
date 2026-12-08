# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::UserMemory::SaveUserMemoryService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, :private, developers: user) }
  let_it_be(:subgroup) { create(:group, :private, parent: group) }
  let_it_be(:project) { create(:project, :private, group: subgroup) }
  let_it_be(:user_project) { create(:project, :private, namespace: user.namespace) }

  let(:service) { described_class.new(name: 'save_user_memory') }
  let(:access_token) { build_stubbed(:personal_access_token, user: user) }
  let(:empty_version) { version_of('') }

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    service.set_cred(current_user: user, access_token: access_token)
  end

  def execute(arguments = {})
    service.execute(params: { name: 'save_user_memory', arguments: arguments })
  end

  def error_text(result)
    result[:content].first[:text]
  end

  def version_of(content)
    Digest::SHA256.hexdigest(content.to_s)
  end

  def stored_memory(namespace = group)
    Ai::NamespaceUserMemory.find_by(user: user, namespace: namespace)
  end

  describe 'class configuration' do
    it 'is registered as an EE custom tool' do
      expect(::EE::Mcp::Tools::Manager::EE_CUSTOM_TOOLS).to include('save_user_memory' => described_class)
    end

    it 'is a destructive write tool' do
      expect(service.annotations).to eq(
        title: 'Save user memory', readOnlyHint: false, destructiveHint: true, idempotentHint: true,
        openWorldHint: false
      )
    end

    it 'belongs to the duo_agent_platform toolset' do
      expect(service.toolset).to eq(:duo_agent_platform)
    end

    it 'locks the full input schema for version 0.1.0' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq({
        type: 'object',
        required: %w[content version],
        properties: {
          content: {
            type: 'string',
            minLength: 1,
            maxLength: 4_000,
            description: 'Complete new memory text, in Markdown.'
          },
          version: {
            type: 'string',
            description: 'Version from get_user_memory or the last save_user_memory call. ' \
              'Refused if memory changed since then.'
          },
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
      { name: 'save_user_memory', arguments: { group_id: group.full_path, content: 'text', version: empty_version } }
    end

    it_behaves_like 'an MCP custom tool authorizing granular tokens', :update_ai_user_memory
  end

  describe '#available?', :request_store do
    before do
      allow(service).to receive(:duo_agent_platform_available?).and_return(true)
    end

    it { expect(service.available?(user)).to be(true) }

    it 'is unavailable when the feature flag is disabled' do
      stub_feature_flags(duo_user_memory: false)

      expect(service.available?(user)).to be(false)
    end
  end

  describe '#execute' do
    it 'creates the memory for the top-level group with the version of empty memory', :aggregate_failures do
      result = execute(group_id: group.full_path, content: 'Use ~backend label', version: empty_version)

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]).to include(
        content: 'Use ~backend label', version: version_of('Use ~backend label')
      )
      expect(result[:structuredContent][:updated_at]).to be_present
      expect(stored_memory.content).to eq('Use ~backend label')
    end

    it 'replaces existing memory when the version matches' do
      memory = create(:namespace_ai_user_memory, user: user, namespace: group, content: 'old')

      result = execute(group_id: group.full_path, content: 'old and new', version: version_of('old'))

      expect(result[:isError]).to be(false)
      expect(memory.reload.content).to eq('old and new')
    end

    it 'stores memory under the top-level group for a project in a subgroup' do
      execute(project_id: project.full_path, content: 'from project', version: empty_version)

      expect(stored_memory.content).to eq('from project')
    end

    it 'only changes the current user\'s memory' do
      other = create(:namespace_ai_user_memory, namespace: group, content: 'Another user')

      execute(group_id: group.full_path, content: 'mine', version: empty_version)

      expect(other.reload.content).to eq('Another user')
    end

    context 'when the version does not match the stored memory' do
      before do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'existing')
      end

      it 'refuses to overwrite memory the agent has not read', :aggregate_failures do
        result = execute(group_id: group.full_path, content: 'only the addition', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:bad_request)
        expect(error_text(result)).to include('Call get_user_memory')
        expect(stored_memory.content).to eq('existing')
      end

      it 'requires the version' do
        result = execute(group_id: group.full_path, content: 'text')

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('version is missing')
        expect(stored_memory.content).to eq('existing')
      end
    end

    context 'when the scope is invalid' do
      it 'requires a scope argument' do
        result = execute(content: 'text', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('Provide exactly one of')
      end

      it 'rejects more than one scope argument' do
        result = execute(group_id: group.full_path, project_id: project.full_path, content: 'text',
          version: empty_version)

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('Provide exactly one of')
      end

      it 'does not reveal a private group the user cannot see' do
        result = execute(group_id: create(:group, :private).full_path, content: 'text', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(error_text(result)).to include('not found or inaccessible')
      end
    end

    context 'when user memory is not available for the scope' do
      it 'does not write memory for a public group the user has not joined', :aggregate_failures do
        public_group = create(:group, :public)

        result = execute(group_id: public_group.full_path, content: 'text', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
        expect(stored_memory(public_group)).to be_nil
      end

      it 'does not write memory for a personal project' do
        result = execute(project_id: user_project.full_path, content: 'text', version: empty_version)

        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
        expect(Ai::NamespaceUserMemory.where(user: user)).not_to exist
      end
    end

    context 'when the content is invalid' do
      it 'requires content, so an omitted or empty value cannot clear memory', :aggregate_failures do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'kept')

        [{}, { content: '' }, { content: nil }].each do |content_argument|
          result = execute(group_id: group.full_path, version: version_of('kept'), **content_argument)

          expect(result[:isError]).to be(true)
          expect(error_text(result)).to include('content is missing')
        end

        expect(stored_memory.content).to eq('kept')
      end

      it 'rejects blank content' do
        result = execute(group_id: group.full_path, content: '   ', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:bad_request)
        expect(error_text(result)).to include("can't be blank")
      end

      it 'rejects content over the length limit' do
        result = execute(group_id: group.full_path, content: 'a' * (Ai::UserMemoryable::MAX_CONTENT_LENGTH + 1),
          version: empty_version)

        expect(result[:isError]).to be(true)
        expect(stored_memory).to be_nil
      end
    end

    context 'when the feature flag is disabled and the tool is called by name' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it 'returns the unavailable message', :aggregate_failures do
        result = execute(group_id: group.full_path, content: 'text', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
        expect(error_text(result)).to eq(Mcp::Tools::UserMemory::ScopedMemory::SAAS_UNAVAILABLE_MESSAGE)
      end
    end

    context 'when the token is missing' do
      it 'returns an unauthorized error and does not write' do
        service.set_cred(current_user: user, access_token: nil)

        result = execute(group_id: group.full_path, content: 'text', version: empty_version)

        expect(result[:isError]).to be(true)
        expect(result[:reason]).to eq(:unauthorized)
        expect(stored_memory).to be_nil
      end
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'stores memory for the organization of the scope' do
        result = execute(group_id: group.full_path, content: 'org memory', version: empty_version)

        expect(result[:isError]).to be(false)
        expect(Ai::OrganizationUserMemory.find_by(user: user, organization: group.organization).content)
          .to eq('org memory')
        expect(Ai::NamespaceUserMemory.where(user: user)).not_to exist
      end
    end
  end
end
