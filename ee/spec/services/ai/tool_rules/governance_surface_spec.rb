# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ToolRules::GovernanceSurface, feature_category: :ai_agents do
  let_it_be(:container) { create(:group) }

  # The Duo Developer flow's real reference; a literal here guards the allowlist against drift.
  let(:duo_developer_flow) { 'developer/v1' }

  describe '.for' do
    context 'when the background-governance flag is enabled' do
      it 'returns :background for a background environment with an allowlisted flow' do
        %w[web ambient].each do |env|
          expect(
            described_class.for(environment: env, container: container, workflow_definition: duo_developer_flow)
          ).to eq(:background)
        end
      end

      it 'returns nil for a reference that is not a catalog flow, even with an allowlisted base name' do
        expect(
          described_class.for(environment: 'web', container: container, workflow_definition: 'developer/not-a-flow')
        ).to be_nil
      end

      it 'returns nil for a background environment when the flow is not allowlisted' do
        %w[web ambient].each do |env|
          expect(
            described_class.for(environment: env, container: container, workflow_definition: 'security_review/v1')
          ).to be_nil
        end
      end

      it 'returns nil for a background environment when no flow is given' do
        expect(described_class.for(environment: 'ambient', container: container)).to be_nil
      end

      it 'never returns :background for a non-background environment even with an allowlisted flow' do
        %w[ide chat chat_partial].each do |env|
          expect(
            described_class.for(environment: env, container: container, workflow_definition: duo_developer_flow)
          ).not_to eq(:background)
        end
      end

      it 'returns nil for a nil environment' do
        expect(
          described_class.for(environment: nil, container: container, workflow_definition: duo_developer_flow)
        ).to be_nil
      end

      it 'evaluates the flag against the root ancestor for a project container' do
        project = create(:project, group: container)

        expect(
          described_class.for(environment: 'web', container: project, workflow_definition: duo_developer_flow)
        ).to eq(:background)
      end
    end

    context 'when the background-governance flag is disabled' do
      before do
        stub_feature_flags(duo_workflow_background_tool_governance: false)
      end

      it 'returns nil even for an allowlisted background flow' do
        expect(
          described_class.for(environment: 'web', container: container, workflow_definition: duo_developer_flow)
        ).to be_nil
      end
    end

    context 'for local environments' do
      it 'returns the environment as the surface' do
        %w[ide chat chat_partial].each do |env|
          expect(described_class.for(environment: env, container: container)).to eq(env.to_sym)
        end
      end

      it 'returns nil for an environment outside the local allowlist' do
        expect(described_class.for(environment: 'external', container: container)).to be_nil
      end

      it 'never resolves a background environment as a local surface' do
        # `web` with a non-allowlisted flow falls through background resolution
        # and must stay on the caller's default, not become a local surface.
        expect(
          described_class.for(environment: 'web', container: container, workflow_definition: 'security_review/v1')
        ).to be_nil
      end

      it 'returns nil for a blank environment' do
        expect(described_class.for(environment: '', container: container)).to be_nil
      end

      it 'evaluates the flag against the root ancestor for a project container' do
        project = create(:project, group: container)

        expect(described_class.for(environment: 'ide', container: project)).to eq(:ide)
      end

      context 'when the local-governance flag is disabled' do
        before do
          stub_feature_flags(duo_workflow_local_tool_governance: false)
        end

        it 'returns UNGOVERNED, not nil, so callers cannot default it to web' do
          expect(described_class.for(environment: 'ide', container: container))
            .to eq(described_class::UNGOVERNED)
        end

        it 'does not affect background resolution' do
          expect(
            described_class.for(environment: 'web', container: container, workflow_definition: duo_developer_flow)
          ).to eq(:background)
        end
      end
    end
  end

  describe 'Slack sessions' do
    let(:slack_flow) { 'slack_assistant/v1' }

    it 'returns MESSAGING for a server-created Slack session' do
      expect(
        described_class.for(
          environment: 'ambient', container: container, workflow_definition: slack_flow, source_type: 'slack'
        )
      ).to eq(described_class::MESSAGING)
    end

    it 'evaluates the flag against the root ancestor for a project container' do
      project = create(:project, group: container)
      stub_feature_flags(duo_tool_governance_messaging_surface: container)

      expect(
        described_class.for(environment: 'ambient', container: project, workflow_definition: slack_flow,
          source_type: :slack)
      ).to eq(described_class::MESSAGING)
    end

    it 'keys on source_type, not the client-supplied workflow definition' do
      %w[web_chat duo_cli_run ide_extension].each do |client_source|
        expect(
          described_class.for(
            environment: 'ambient', container: container, workflow_definition: slack_flow, source_type: client_source
          )
        ).to be_nil
      end

      expect(described_class.for(environment: 'ambient', container: container, workflow_definition: slack_flow))
        .to be_nil
    end

    it 'resolves the Slack flow as defined in the catalog, whatever its environment' do
      flow = ::Ai::Catalog::FoundationalFlow.slack_assistant_v1

      %W[#{flow.environment} ambient web chat chat_partial ide external].each do |environment|
        expect(
          described_class.for(
            environment: environment, container: container,
            workflow_definition: flow.foundational_flow_reference, source_type: :slack
          )
        ).to eq(described_class::MESSAGING)
      end
    end

    # A real Slack session is INTERACTIVE, which stores no execution_mode.
    context 'with a classified Slack session' do
      using RSpec::Parameterized::TableSyntax

      where(:classification_name, :execution_mode) do
        :INTERACTIVE | nil
        :BACKGROUND  | :background
      end

      with_them do
        let(:classification) do
          ::Ai::DuoWorkflows::FlowExecutionAuthorizer::Classification.const_get(classification_name, false)
        end

        it 'resolves the messaging surface', :aggregate_failures do
          workflow = build(:duo_workflows_workflow, project: create(:project, group: container),
            environment: :ambient, execution_mode: execution_mode, workflow_definition: slack_flow,
            source_type: :slack)

          expect(
            described_class.from_classification(
              classification, container: container, workflow_definition: slack_flow, environment: 'ambient',
              source_type: :slack
            )
          ).to eq(described_class::MESSAGING)
          expect(described_class.from_workflow(workflow)).to eq(described_class::MESSAGING)
        end
      end
    end

    it 'keeps other flows started from Slack on the caller default' do
      expect(
        described_class.for(
          environment: 'ambient', container: container, workflow_definition: 'security_review/v1', source_type: 'slack'
        )
      ).to be_nil
      expect(described_class.for(environment: 'ambient', container: container, source_type: 'slack')).to be_nil
    end

    it 'keeps background flows started from Slack on the background surface' do
      expect(
        described_class.for(
          environment: 'ambient', container: container, workflow_definition: duo_developer_flow, source_type: 'slack'
        )
      ).to eq(described_class::BACKGROUND)
    end

    context 'when the duo_tool_governance_messaging_surface flag is disabled' do
      before do
        stub_feature_flags(duo_tool_governance_messaging_surface: false)
      end

      it 'keeps Slack sessions on the caller default, as before' do
        expect(
          described_class.for(
            environment: 'ambient', container: container, workflow_definition: slack_flow, source_type: 'slack'
          )
        ).to be_nil
        expect(
          described_class.from_environment('ambient', container: container, workflow_definition: slack_flow,
            source_type: 'slack')
        ).to eq(described_class::WEB)
      end
    end
  end

  describe '.messaging_surface_enabled?' do
    let_it_be(:subgroup) { create(:group, parent: container) }

    it 'checks the flag on the root ancestor' do
      stub_feature_flags(duo_tool_governance_messaging_surface: container)

      expect(described_class.messaging_surface_enabled?(subgroup)).to be(true)
      expect(described_class.messaging_surface_enabled?(create(:group))).to be(false)
    end

    it 'is disabled without a namespace when the flag is scoped to a group' do
      stub_feature_flags(duo_tool_governance_messaging_surface: container)

      expect(described_class.messaging_surface_enabled?(nil)).to be(false)
    end

    it 'is disabled when the flag is off' do
      stub_feature_flags(duo_tool_governance_messaging_surface: false)

      expect(described_class.messaging_surface_enabled?(subgroup)).to be(false)
    end
  end

  describe '.from_environment' do
    it 'returns what .for resolves when it resolves a surface', :aggregate_failures do
      expect(described_class.from_environment('ambient', container: container, workflow_definition: duo_developer_flow))
        .to eq(described_class::BACKGROUND)
      expect(described_class.from_environment('ide', container: container)).to eq(:ide)
    end

    it 'returns UNGOVERNED for a local environment when the local-governance flag is disabled' do
      stub_feature_flags(duo_workflow_local_tool_governance: false)

      expect(described_class.from_environment('ide', container: container)).to eq(described_class::UNGOVERNED)
    end

    it 'falls back to WEB where .for resolves nil' do
      stub_feature_flags(duo_workflow_background_tool_governance: false)

      expect(described_class.from_environment('web', container: container, workflow_definition: duo_developer_flow))
        .to eq(described_class::WEB)
    end
  end

  describe '.for_local_caller' do
    it 'resolves LOCAL when the local-governance flag is enabled' do
      stub_feature_flags(duo_workflow_local_tool_governance: true)

      expect(described_class.for_local_caller(container: container)).to eq(described_class::LOCAL)
    end

    it 'resolves UNGOVERNED when the local-governance flag is disabled' do
      stub_feature_flags(duo_workflow_local_tool_governance: false)

      expect(described_class.for_local_caller(container: container)).to eq(described_class::UNGOVERNED)
    end

    it 'checks the flag globally when there is no container' do
      stub_feature_flags(duo_workflow_local_tool_governance: true)

      expect(described_class.for_local_caller(container: nil)).to eq(described_class::LOCAL)
    end
  end

  describe '.background_or_web' do
    it 'resolves WEB for a flow outside the allowlist' do
      expect(described_class.background_or_web(container: container, workflow_definition: 'chat'))
        .to eq(described_class::WEB)
    end

    it 'resolves WEB when the background-governance flag is disabled' do
      stub_feature_flags(duo_workflow_background_tool_governance: false)

      expect(described_class.background_or_web(container: container, workflow_definition: duo_developer_flow))
        .to eq(described_class::WEB)
    end

    it 'checks the flag globally when there is no container' do
      stub_feature_flags(duo_workflow_background_tool_governance: true)

      expect(described_class.background_or_web(container: nil, workflow_definition: duo_developer_flow))
        .to eq(described_class::BACKGROUND)
    end
  end

  describe '.from_classification' do
    let(:classification_class) { ::Ai::DuoWorkflows::FlowExecutionAuthorizer::Classification }

    def resolve(classification, environment)
      described_class.from_classification(
        classification, container: container, workflow_definition: duo_developer_flow, environment: environment
      )
    end

    it 'falls back to the environment when the run is unclassified' do
      expect(resolve(nil, 'web')).to eq(described_class::BACKGROUND)
    end

    it 'resolves LOCAL for a client-executed run whatever the environment says' do
      expect(resolve(classification_class::CLIENT, 'web')).to eq(described_class::LOCAL)
    end

    it 'keeps a local environment for a client-executed run' do
      expect(resolve(classification_class::CLIENT, 'ide')).to eq(:ide)
    end

    it 'resolves BACKGROUND for a background run whatever the environment says' do
      expect(resolve(classification_class::BACKGROUND, 'ide')).to eq(described_class::BACKGROUND)
    end

    it 'resolves an interactive run like a background run' do
      expect(resolve(classification_class::INTERACTIVE, 'ide')).to eq(described_class::BACKGROUND)
    end
  end

  describe '.from_workflow' do
    let_it_be(:project) { create(:project, group: container) }

    let(:workflow) do
      build(:duo_workflows_workflow, project: project, environment: environment, execution_mode: execution_mode,
        workflow_definition: duo_developer_flow)
    end

    subject(:surface) { described_class.from_workflow(workflow) }

    context 'when the workflow is unclassified' do
      let(:execution_mode) { nil }
      let(:environment) { 'ide' }

      it 'falls back to the environment-keyed resolution' do
        expect(surface).to eq(:ide)
      end
    end

    context 'when the workflow is client-executed' do
      let(:execution_mode) { :client }
      let(:environment) { 'web' }

      it 'resolves the local surface whatever the stored environment says' do
        expect(surface).to eq(described_class::LOCAL)
      end

      it 'is ungoverned when local governance is off' do
        stub_feature_flags(duo_workflow_local_tool_governance: false)

        expect(surface).to eq(described_class::UNGOVERNED)
      end

      context 'with a local environment' do
        let(:environment) { 'ide' }

        it 'keeps it, so auto-mode promotion still sees an ide session' do
          expect(surface).to eq(:ide)
        end
      end

      context 'with the external environment' do
        let(:environment) { 'external' }

        it 'resolves the local surface' do
          expect(surface).to eq(described_class::LOCAL)
        end
      end
    end

    context 'when the workflow is background' do
      let(:execution_mode) { :background }
      let(:environment) { 'ide' }

      it 'resolves the background surface whatever the stored environment says' do
        expect(surface).to eq(described_class::BACKGROUND)
      end

      it 'resolves web, not ungoverned, when both governance flags are off' do
        stub_feature_flags(duo_workflow_local_tool_governance: false, duo_workflow_background_tool_governance: false)

        expect(surface).to eq(described_class::WEB)
      end
    end
  end

  describe '.ungoverned?' do
    it 'recognises only the sentinel', :aggregate_failures do
      expect(described_class.ungoverned?(described_class::UNGOVERNED)).to be(true)
      expect(described_class.ungoverned?(:web)).to be(false)
      expect(described_class.ungoverned?(:ide)).to be(false)
      expect(described_class.ungoverned?(nil)).to be(false)
    end
  end

  describe '.background_fail_closed?' do
    let_it_be(:subgroup) { create(:group, parent: container) }

    it 'is true for the opted-in root and its subgroups' do
      stub_feature_flags(duo_workflow_background_fail_closed: container)

      expect(described_class.background_fail_closed?(subgroup)).to be(true)
    end

    it 'is false while background governance is off for the namespace' do
      stub_feature_flags(duo_workflow_background_fail_closed: container, duo_workflow_background_tool_governance: false)

      expect(described_class.background_fail_closed?(container)).to be(false)
    end

    it 'is false for a namespace that did not opt in' do
      stub_feature_flags(duo_workflow_background_fail_closed: create(:group))

      expect(described_class.background_fail_closed?(container)).to be(false)
    end

    it 'is false without a namespace' do
      stub_feature_flags(duo_workflow_background_fail_closed: container)

      expect(described_class.background_fail_closed?(nil)).to be(false)
    end
  end

  describe '.retarget' do
    let_it_be(:other) { create(:group) }

    it 'keeps background when the other group governs background flows' do
      stub_feature_flags(duo_workflow_background_tool_governance: other)

      expect(described_class.retarget(:background, other)).to eq(:background)
    end

    it 'falls back to ambient (web rules) when the other group does not govern background flows' do
      stub_feature_flags(duo_workflow_background_tool_governance: container)

      expect(described_class.retarget(:background, other)).to eq(:ambient)
    end

    it 'keeps messaging when the other group has the messaging surface' do
      stub_feature_flags(duo_tool_governance_messaging_surface: other)

      expect(described_class.retarget(:messaging, other)).to eq(:messaging)
    end

    it 'falls back to ambient (web rules) when the other group does not have the messaging surface' do
      stub_feature_flags(duo_tool_governance_messaging_surface: container)

      expect(described_class.retarget(:messaging, other)).to eq(:ambient)
    end

    it 'keeps a local surface when the other group governs local sessions' do
      stub_feature_flags(duo_workflow_local_tool_governance: other)

      expect(described_class.retarget(:ide, other)).to eq(:ide)
    end

    it 'is ungoverned for a local surface the other group does not govern' do
      stub_feature_flags(duo_workflow_local_tool_governance: container)

      expect(described_class.retarget(:chat, other)).to eq(described_class::UNGOVERNED)
    end

    it 'is ungoverned for the resolved local surface the other group does not govern' do
      stub_feature_flags(duo_workflow_local_tool_governance: container)

      expect(described_class.retarget(described_class::LOCAL, other)).to eq(described_class::UNGOVERNED)
    end

    it 'keeps any other surface', :aggregate_failures do
      expect(described_class.retarget(:web, other)).to eq(:web)
      expect(described_class.retarget('ambient', other)).to eq('ambient')
    end
  end

  describe '.relaxed_defaults?' do
    let_it_be(:subgroup) { create(:group, parent: container) }
    let_it_be(:sub_subgroup) { create(:group, parent: subgroup) }

    it 'is true for the opted-in root and its nested subgroups', :aggregate_failures do
      stub_feature_flags(duo_tool_governance_relaxed_defaults: container)

      expect(described_class.relaxed_defaults?(container)).to be(true)
      expect(described_class.relaxed_defaults?(subgroup)).to be(true)
      expect(described_class.relaxed_defaults?(sub_subgroup)).to be(true)
    end

    it 'is false for a namespace that did not opt in' do
      stub_feature_flags(duo_tool_governance_relaxed_defaults: create(:group))

      expect(described_class.relaxed_defaults?(container)).to be(false)
    end

    it 'is false without a namespace' do
      stub_feature_flags(duo_tool_governance_relaxed_defaults: container)

      expect(described_class.relaxed_defaults?(nil)).to be(false)
    end
  end

  # Guards the shape of gitlab-org/gitlab#622602: `nil` must stay distinguishable from
  # "this session must not be governed". Adding an environment to LOCAL_ENVIRONMENTS or
  # BACKGROUND_ENVIRONMENTS means adding a row here, which forces the author to state
  # what an unconfigured user on that surface should experience.
  describe 'surface resolution matrix' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:matrix_group) { create(:group) }
    let_it_be(:matrix_flow) { 'developer/v1' }

    where(:environment, :definition, :local_flag, :background_flag, :expected) do
      'web'          | nil | false | false | nil
      'web'          | ref(:matrix_flow) | false | true  | :background
      'web'          | ref(:matrix_flow) | false | false | nil
      'ambient'      | nil            | false | false | nil
      'ide'          | nil            | false | false | :ungoverned
      'ide'          | nil            | true  | false | :ide
      'chat'         | nil            | false | false | :ungoverned
      'chat'         | nil            | true  | false | :chat
      'chat_partial' | nil            | false | false | :ungoverned
      'chat_partial' | nil            | true  | false | :chat_partial
      'ambient'      | ref(:matrix_flow) | false | true | :background
      'external'     | nil            | false | false | nil
      nil            | nil            | false | false | nil
      'ide'          | nil            | true  | true  | :ide
      'web'          | ref(:matrix_flow) | true | true | :background
    end

    with_them do
      before do
        stub_feature_flags(
          duo_workflow_local_tool_governance: local_flag,
          duo_workflow_background_tool_governance: background_flag
        )
      end

      it 'resolves as stated' do
        expect(
          described_class.for(
            environment: environment, container: matrix_group, workflow_definition: definition
          )
        ).to eq(expected)
      end
    end
  end

  # Every environment a Slack-sourced or client-sourced session can carry, with the messaging flag
  # on and off. Only a server-set `slack` source may reach the messaging surface, on any environment.
  describe 'messaging surface matrix' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:matrix_group) { create(:group) }

    where(:environment, :source_type, :messaging_flag, :expected) do
      'ambient'      | 'slack'    | true  | :messaging
      'ambient'      | 'slack'    | false | nil
      'web'          | 'slack'    | true  | :messaging
      'ambient'      | 'web_chat' | true  | nil
      'ambient'      | nil        | true  | nil
      'web'          | nil        | true  | nil
      'ide'          | 'slack'    | true  | :messaging
      'chat'         | 'slack'    | true  | :messaging
      'chat'         | 'slack'    | false | :chat
      'chat_partial' | 'slack'    | true  | :messaging
      'external'     | 'slack'    | true  | :messaging
      nil            | 'slack'    | true  | :messaging
    end

    with_them do
      before do
        stub_feature_flags(duo_tool_governance_messaging_surface: messaging_flag)
      end

      it 'resolves as stated' do
        expect(
          described_class.for(
            environment: environment, container: matrix_group, workflow_definition: 'slack_assistant/v1',
            source_type: source_type
          )
        ).to eq(expected)
      end
    end
  end
end
