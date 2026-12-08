# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowsMetadataService, feature_category: :duo_agent_platform do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:namespace) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, namespace: create(:group)) }

  let(:current_user) { user }
  let(:scoped_namespace) { nil }
  let(:scoped_project) { nil }

  let(:client_type) { nil }

  subject(:capabilities) do
    described_class.new(
      current_user: current_user,
      namespace: scoped_namespace,
      project: scoped_project,
      client_type: client_type
    ).execute
  end

  before do
    stub_feature_flags(duo_cli_developer_4: false)

    allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
      allow(client).to receive(:list_capabilities)
        .and_return(ServiceResponse.success(payload: { capabilities: [] }))
    end
  end

  it 'always includes the static Rails capabilities' do
    expect(capabilities).to include(
      { name: 'job_trace_pagination', metadata: nil },
      { name: 'tool_call_approval_source', metadata: nil },
      { name: 'incremental_checkpoints', metadata: nil },
      { name: 'incremental_checkpoints_only', metadata: nil },
      { name: 'idle_status_event', metadata: nil },
      { name: 'pull_ai_catalog_items', metadata: nil }
    )
  end

  describe 'advanced_search capability' do
    context 'when no namespace or project is given' do
      it 'does not include advanced_search' do
        allow(::Gitlab::CurrentSettings).to receive(:search_using_elasticsearch?).and_return(false)

        expect(capabilities.pluck(:name)).not_to include('advanced_search')
      end
    end

    context 'when a namespace is given' do
      let(:scoped_namespace) { namespace }

      it 'includes advanced_search when enabled for the namespace' do
        allow(::Gitlab::CurrentSettings).to receive(:search_using_elasticsearch?)
          .with(scope: namespace).and_return(true)

        expect(capabilities).to include({ name: 'advanced_search', metadata: nil })
      end

      it 'does not include advanced_search when disabled for the namespace' do
        allow(::Gitlab::CurrentSettings).to receive(:search_using_elasticsearch?)
          .with(scope: namespace).and_return(false)

        expect(capabilities.pluck(:name)).not_to include('advanced_search')
      end
    end

    context 'when a project is given' do
      let(:scoped_project) { project }

      it 'checks elasticsearch scope against the project, not a namespace' do
        expect(::Gitlab::CurrentSettings).to receive(:search_using_elasticsearch?)
          .with(scope: project).and_return(true)

        expect(capabilities).to include({ name: 'advanced_search', metadata: nil })
      end
    end

    context 'when both a namespace and a project are given' do
      let(:scoped_namespace) { namespace }
      let(:scoped_project) { project }

      it 'prioritizes the project over the namespace' do
        expect(::Gitlab::CurrentSettings).to receive(:search_using_elasticsearch?)
          .with(scope: project).and_return(false)

        capabilities
      end
    end
  end

  describe 'checkout_code_review capability' do
    let(:scoped_project) { project }
    let(:advertised) { true }

    before do
      allow(::Ai::DuoWorkflows::CheckoutCodeReview).to receive(:advertised?).and_return(false)
      allow(::Ai::DuoWorkflows::CheckoutCodeReview).to receive(:advertised?)
        .with(user: user, project: project).and_return(advertised)
    end

    it 'includes checkout_code_review when it is advertised for the user and the project' do
      expect(capabilities).to include({ name: 'checkout_code_review', metadata: nil })
    end

    context 'when it is not advertised for the user and the project' do
      let(:advertised) { false }

      it 'does not include checkout_code_review' do
        expect(capabilities.pluck(:name)).not_to include('checkout_code_review')
      end
    end

    context 'when only a namespace is given' do
      let(:scoped_project) { nil }
      let(:scoped_namespace) { namespace }

      it 'does not include checkout_code_review' do
        expect(capabilities.pluck(:name)).not_to include('checkout_code_review')
      end
    end

    context 'when there is no current user' do
      let(:current_user) { nil }

      it 'does not include checkout_code_review' do
        expect(capabilities.pluck(:name)).not_to include('checkout_code_review')
      end
    end
  end

  describe 'image_response capability' do
    it 'includes image_response when dap_tool_image_input is enabled for the user' do
      stub_feature_flags(dap_tool_image_input: user)

      expect(capabilities).to include({ name: 'image_response', metadata: nil })
    end

    it 'does not include image_response when dap_tool_image_input is disabled' do
      stub_feature_flags(dap_tool_image_input: false)

      expect(capabilities.pluck(:name)).not_to include('image_response')
    end

    context 'when there is no current user' do
      let(:current_user) { nil }

      it 'does not include image_response' do
        expect(capabilities.pluck(:name)).not_to include('image_response')
      end
    end
  end

  describe 'duo_developer capability' do
    context 'when client_type is nil' do
      it 'includes the capability when duo_cli_default_flow is enabled (backwards-compatible fallback)' do
        stub_feature_flags(duo_cli_default_flow: user, duo_cli_local_review: false)

        expect(capabilities).to include(
          {
            name: 'duo_developer',
            metadata: {
              flow_config_id: 'developer',
              flow_config_schema_version: 'v1',
              flow_version: '2.0.0-interactive'
            }
          }
        )
      end

      it 'does not include the capability when duo_cli_default_flow is disabled' do
        stub_feature_flags(duo_cli_default_flow: false)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end

      it 'does not include the capability when only duo_ide_default_flow is enabled' do
        stub_feature_flags(duo_cli_default_flow: false, duo_ide_default_flow: user)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end
    end

    context 'when client_type is :cli' do
      let(:client_type) { :cli }

      it 'includes the capability when duo_cli_default_flow is enabled' do
        stub_feature_flags(duo_cli_default_flow: user, duo_cli_local_review: false)

        expect(capabilities).to include(
          {
            name: 'duo_developer',
            metadata: {
              flow_config_id: 'developer',
              flow_config_schema_version: 'v1',
              flow_version: '2.0.0-interactive'
            }
          }
        )
      end

      it 'does not include the capability when duo_cli_default_flow is disabled' do
        stub_feature_flags(duo_cli_default_flow: false)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end

      it 'does not include the capability when duo_ide_default_flow is enabled but duo_cli_default_flow is disabled' do
        stub_feature_flags(duo_cli_default_flow: false, duo_ide_default_flow: user)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end
    end

    context 'when client_type is :ide' do
      let(:client_type) { :ide }

      it 'includes the capability when duo_ide_default_flow is enabled' do
        stub_feature_flags(duo_ide_default_flow: user, duo_cli_local_review: false)

        expect(capabilities).to include(
          {
            name: 'duo_developer',
            metadata: {
              flow_config_id: 'developer',
              flow_config_schema_version: 'v1',
              flow_version: '2.0.0-interactive'
            }
          }
        )
      end

      it 'does not include the capability when duo_ide_default_flow is disabled' do
        stub_feature_flags(duo_ide_default_flow: false)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end

      it 'does not include the capability when duo_cli_default_flow is enabled but duo_ide_default_flow is disabled' do
        stub_feature_flags(duo_ide_default_flow: false, duo_cli_default_flow: user)

        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end
    end

    context 'when current_user is nil' do
      let(:current_user) { nil }
      let(:client_type) { :cli }

      it 'does not include the duo_developer capability' do
        expect(capabilities.pluck(:name)).not_to include('duo_developer')
      end
    end

    describe 'flow_version' do
      def flow_version
        capabilities.find { |capability| capability[:name] == 'duo_developer' }.dig(:metadata, :flow_version)
      end

      context 'when client_type is :cli' do
        let(:client_type) { :cli }

        before do
          stub_feature_flags(duo_cli_default_flow: user)
        end

        it 'is 2.0.0-interactive when duo_cli_local_review is disabled' do
          stub_feature_flags(duo_cli_local_review: false)

          expect(flow_version).to eq('2.0.0-interactive')
        end

        it 'is 2.1.0-interactive when duo_cli_local_review is enabled' do
          stub_feature_flags(duo_cli_local_review: user)

          expect(flow_version).to eq('2.1.0-interactive')
        end
      end

      context 'when client_type is :ide' do
        let(:client_type) { :ide }

        before do
          stub_feature_flags(duo_ide_default_flow: user)
        end

        it 'is always 2.0.0-interactive even when duo_cli_local_review is enabled' do
          stub_feature_flags(duo_cli_local_review: user)

          expect(flow_version).to eq('2.0.0-interactive')
        end
      end

      context 'when duo_cli_developer_4 is enabled' do
        before do
          stub_feature_flags(duo_cli_default_flow: user, duo_ide_default_flow: user, duo_cli_local_review: user)
        end

        where(:client_type) { [nil, :cli, :ide] }

        with_them do
          it 'is 4.0.0 for the user' do
            stub_feature_flags(duo_cli_developer_4: user)

            expect(flow_version).to eq('4.0.0')
          end
        end

        context 'for the top-level group of the given project' do
          let(:client_type) { :cli }
          let(:scoped_project) { project }

          it 'is 4.0.0' do
            stub_feature_flags(duo_cli_developer_4: project.root_ancestor)

            expect(flow_version).to eq('4.0.0')
          end
        end

        context 'for the top-level group of the given namespace' do
          let(:client_type) { :cli }
          let(:scoped_namespace) { create(:group, parent: namespace) }

          it 'is 4.0.0' do
            stub_feature_flags(duo_cli_developer_4: namespace)

            expect(flow_version).to eq('4.0.0')
          end
        end

        context 'for another group' do
          let(:client_type) { :cli }
          let(:scoped_project) { project }

          it 'keeps the version the other flags select' do
            stub_feature_flags(duo_cli_developer_4: namespace)

            expect(flow_version).to eq('2.1.0-interactive')
          end
        end
      end
    end
  end

  describe 'Duo Workflow Service capabilities' do
    context 'when current_user is nil' do
      let(:current_user) { nil }

      it 'does not call the Duo Workflow Service' do
        expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).not_to receive(:new)

        capabilities
      end
    end

    context 'when a project is given' do
      let(:scoped_project) { project }

      it 'passes the project as the container to the client' do
        expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new).with(
          hash_including(container: project)
        ).and_call_original

        capabilities
      end
    end

    context 'when a namespace is given' do
      let(:scoped_namespace) { namespace }

      it 'passes the namespace as the container to the client' do
        expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new).with(
          hash_including(container: namespace)
        ).and_call_original

        capabilities
      end
    end

    context 'when ListCapabilities succeeds' do
      before do
        allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          allow(client).to receive(:list_capabilities).and_return(
            ServiceResponse.success(payload: { capabilities: [{ name: 'mcp_tools', metadata: nil }] })
          )
        end
      end

      it 'includes the capabilities returned by the Duo Workflow Service' do
        expect(capabilities).to include({ name: 'mcp_tools', metadata: nil })
      end
    end

    context 'when ListCapabilities fails' do
      before do
        allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          allow(client).to receive(:list_capabilities).and_return(ServiceResponse.error(message: 'boom'))
        end
      end

      it 'does not raise and omits Duo Workflow Service capabilities' do
        expect(capabilities.pluck(:name)).not_to include('mcp_tools')
      end
    end

    context 'when calling the Duo Workflow Service raises' do
      before do
        allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          allow(client).to receive(:list_capabilities).and_raise(StandardError, 'connection refused')
        end
      end

      it 'does not raise and omits Duo Workflow Service capabilities' do
        expect { capabilities }.not_to raise_error
      end
    end

    context 'when filtering tool approval capabilities' do
      let(:dws_response) do
        ServiceResponse.success(
          payload: {
            capabilities: [
              { name: 'tool_call_approval', metadata: nil },
              { name: 'tool_call_pattern_approval', metadata: nil },
              { name: 'mcp_tools', metadata: nil }
            ]
          }
        )
      end

      before do
        allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          allow(client).to receive(:list_capabilities).and_return(dws_response)
        end
      end

      context 'when no namespace or project is given' do
        it 'filters out the tool approval capabilities' do
          expect(capabilities.pluck(:name)).to include('mcp_tools')
          expect(capabilities.pluck(:name)).not_to include('tool_call_approval', 'tool_call_pattern_approval')
        end
      end

      context 'when tool approval for session is disabled for the namespace' do
        let(:scoped_namespace) { namespace }

        it 'filters out the tool approval capabilities' do
          expect(capabilities.pluck(:name)).not_to include('tool_call_approval', 'tool_call_pattern_approval')
        end
      end

      context 'when tool approval for session is enabled for the namespace' do
        let(:scoped_namespace) { namespace }

        before do
          namespace.reload.namespace_settings.update!(tool_approval_for_session_enabled: true)
        end

        it 'keeps the tool approval capabilities' do
          expect(capabilities.pluck(:name)).to include('tool_call_approval')
        end
      end

      context 'when tool approval for session is disabled for the project' do
        let(:scoped_project) { project }

        it 'filters out the tool approval capabilities' do
          expect(capabilities.pluck(:name)).not_to include('tool_call_approval', 'tool_call_pattern_approval')
        end
      end

      context 'when tool approval for session is enabled for the project' do
        let(:scoped_project) { project }

        before do
          project.reload.project_setting.update!(tool_approval_for_session_enabled: true)
        end

        it 'keeps the tool approval capabilities' do
          expect(capabilities.pluck(:name)).to include('tool_call_approval')
        end
      end

      context 'when both a namespace and a project are given' do
        let(:scoped_namespace) { namespace }
        let(:scoped_project) { project }

        before do
          namespace.reload.namespace_settings.update!(tool_approval_for_session_enabled: true)
          # Guard against another example in this file leaving the in-memory
          # `project_setting` association stale (its underlying row is rolled
          # back, but the association proxy on the shared `let_it_be` object
          # isn't automatically reloaded).
          project.reload
        end

        it 'prioritizes the project setting over the namespace setting' do
          expect(capabilities.pluck(:name)).not_to include('tool_call_approval', 'tool_call_pattern_approval')
        end
      end
    end

    describe 'duo_auto_mode capability' do
      context 'when no namespace or project is given' do
        it 'does not include duo_auto_mode' do
          expect(capabilities.pluck(:name)).not_to include('duo_auto_mode')
        end
      end

      context 'when duo_auto_mode is disabled for the namespace' do
        let(:scoped_namespace) { namespace }

        before do
          namespace.reload.namespace_settings.update!(duo_auto_mode_enabled: false)
        end

        it 'does not include duo_auto_mode' do
          expect(capabilities.pluck(:name)).not_to include('duo_auto_mode')
        end
      end

      context 'when duo_auto_mode is enabled for the namespace' do
        let(:scoped_namespace) { namespace }

        before do
          namespace.reload.namespace_settings.update!(duo_auto_mode_enabled: true)
        end

        it 'includes duo_auto_mode' do
          expect(capabilities).to include({ name: 'duo_auto_mode', metadata: nil })
        end
      end

      context 'when duo_auto_mode is enabled for the project' do
        let(:scoped_project) { project }

        before do
          project.reload.project_setting.update!(duo_auto_mode_enabled: true)
        end

        it 'includes duo_auto_mode' do
          expect(capabilities).to include({ name: 'duo_auto_mode', metadata: nil })
        end
      end

      context 'when the duo_auto_mode feature flag is disabled' do
        let(:scoped_namespace) { namespace }

        before do
          stub_feature_flags(duo_auto_mode: false)
          namespace.reload.namespace_settings.update!(duo_auto_mode_enabled: true)
        end

        it 'does not include duo_auto_mode' do
          expect(capabilities.pluck(:name)).not_to include('duo_auto_mode')
        end
      end

      context 'when both a namespace and a project are given' do
        let(:scoped_namespace) { namespace }
        let(:scoped_project) { project }

        before do
          namespace.reload.namespace_settings.update!(duo_auto_mode_enabled: true)
          # See the tool-approval example above: guard against a stale in-memory
          # `project_setting` association from another example in this file.
          project.reload
        end

        it 'prioritizes the project setting over the namespace setting' do
          expect(capabilities.pluck(:name)).not_to include('duo_auto_mode')
        end
      end
    end

    describe 'self-hosted DWS client configuration' do
      let_it_be(:self_hosted_model) { create(:ai_self_hosted_model) }
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, :duo_agent_platform, self_hosted_model: self_hosted_model)
      end

      let(:scoped_project) { project }
      let(:self_hosted_url) { 'dws.example.com:50052' }
      let(:self_hosted_secure) { false }

      before do
        stub_application_setting(
          duo_agent_platform_service_url: self_hosted_url,
          self_hosted_duo_agent_platform_service_secure: self_hosted_secure
        )
      end

      it 'initializes the DWS client with the self-hosted URL and secure setting' do
        expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new)
          .with(hash_including(
            duo_workflow_service_url: self_hosted_url,
            secure: self_hosted_secure
          ))

        capabilities
      end

      it 'signs the DWS request from the feature setting that chose the URL' do
        expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new)
          .with(hash_including(duo_workflow_service_url: self_hosted_url, feature_setting: feature_setting))

        capabilities
      end

      context 'when self-hosted secure is enabled' do
        let(:self_hosted_secure) { true }

        it 'initializes the DWS client with secure: true' do
          expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new)
            .with(hash_including(
              duo_workflow_service_url: self_hosted_url,
              secure: true
            ))

          capabilities
        end
      end

      context 'when self-hosted URL is different' do
        let(:self_hosted_url) { 'other-server:9090' }

        it 'initializes the DWS client with the updated URL' do
          expect(::Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new)
            .with(hash_including(
              duo_workflow_service_url: 'other-server:9090',
              secure: self_hosted_secure
            ))

          capabilities
        end
      end
    end

    describe 'caching', :use_clean_rails_memory_store_caching do
      it 'only calls the Duo Workflow Service once for successful responses' do
        expect_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          expect(client).to receive(:list_capabilities).once.and_return(
            ServiceResponse.success(payload: { capabilities: [{ name: 'mcp_tools', metadata: nil }] })
          )
        end

        capabilities
        second_call = described_class.new(current_user: current_user).execute

        expect(second_call).to include({ name: 'mcp_tools', metadata: nil })
      end

      it 'does not cache failed responses' do
        allow_next_instance_of(::Ai::DuoWorkflow::DuoWorkflowService::Client) do |client|
          allow(client).to receive(:list_capabilities).and_return(ServiceResponse.error(message: 'boom'))
        end

        capabilities

        expect(Rails.cache.read(described_class::DWS_CAPABILITIES_CACHE_KEY)).to be_nil
      end
    end
  end
end
