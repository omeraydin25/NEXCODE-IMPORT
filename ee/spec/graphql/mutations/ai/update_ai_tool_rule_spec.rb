# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::UpdateAiToolRule, feature_category: :ai_agents do
  include GraphqlHelpers

  # Specs enable flags by default; pin the shipped fail-open background default.
  before do
    stub_feature_flags(duo_workflow_background_fail_closed: false, duo_tool_governance_relaxed_defaults: false)
  end

  subject(:mutation) { described_class }

  it { is_expected.to have_graphql_name('UpdateAiToolRule') }

  it { is_expected.to have_graphql_fields(:tool_rule, :errors, :client_mutation_id) }

  it 'has expected arguments' do
    is_expected.to have_graphql_arguments(
      :full_path,
      :project_path,
      :tool_id,
      :web_access,
      :local_access,
      :background_access,
      :external_surface_access,
      :unset_access_types,
      :client_mutation_id
    )
  end

  describe '#resolve' do
    let_it_be(:namespace) { create(:group) }
    let_it_be(:owner) { create(:user, owner_of: namespace) }
    let_it_be(:developer) { create(:user, developer_of: namespace) }

    let(:current_user) { owner }
    let(:tool_id) { 'create_issue' }
    let(:web_access) { 'ask' }
    let(:local_access) { nil }
    let(:mutation_params) do
      {
        full_path: namespace.full_path,
        tool_id: tool_id,
        web_access: web_access,
        local_access: local_access
      }
    end

    subject(:result) { resolve(described_class, args: mutation_params, ctx: { current_user: current_user }) }

    before do
      ::Ai::ToolRules::Registry.instance_variable_set(:@all_tool_names, nil)
      ::Ai::ToolRules::Registry.instance_variable_set(:@catalog_tool_names, nil)
      ::Ai::ToolRules::Registry.instance_variable_set(:@action_type_for, nil)
    end

    context 'when the user is not authorized' do
      let(:current_user) { developer }

      it 'raises ResourceNotAvailable' do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when the namespace does not exist' do
      let(:mutation_params) { { full_path: 'non/existent', tool_id: tool_id, web_access: web_access } }

      it 'raises ResourceNotAvailable' do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when namespace is not a root namespace' do
      let(:subgroup) { create(:group, parent: namespace) }
      let(:mutation_params) { { full_path: subgroup.full_path, tool_id: tool_id, web_access: web_access } }

      it 'raises ResourceNotAvailable' do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when the tool_id is not a known tool name' do
      let(:tool_id) { 'invented_tool' }

      it 'returns an argument error' do
        expect(result).to be_a(Gitlab::Graphql::Errors::ArgumentError)
      end
    end

    context 'when the tool_id is a first-party client tool' do
      let(:tool_id) { 'mcp__duo__review' }

      it 'saves the rule when the flag is on for the root group', :aggregate_failures do
        stub_feature_flags(duo_cli_first_party_tools: namespace)

        expect(result[:tool_rule]).to include(id: tool_id, category: 'Duo CLI', source: 'mcp', web_access: 'ask')
        expect(result[:errors]).to be_empty
      end

      it 'returns an argument error when the flag is on only for another root group' do
        stub_feature_flags(duo_cli_first_party_tools: create(:group))

        expect(result).to be_a(Gitlab::Graphql::Errors::ArgumentError)
      end
    end

    context 'when current_user cannot access the project' do
      let_it_be(:other_namespace) { create(:group) }
      let_it_be(:private_project) { create(:project, :private, namespace: other_namespace) }

      let(:mutation_params) do
        {
          full_path: namespace.full_path,
          project_path: private_project.full_path,
          tool_id: tool_id,
          web_access: web_access
        }
      end

      it 'raises ResourceNotAvailable' do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when the user is authorized' do
      it 'creates a new rule and returns the correct fields', :aggregate_failures do
        expect(result[:tool_rule][:web_access]).to eq('ask')
        expect(result[:errors]).to be_empty
      end

      context 'when the first group rule for a tool sets one access type' do
        let(:web_access) { 'deny' }

        it 'returns effective values for the other two, with Background following the Cloud Deny',
          :aggregate_failures do
          expect(result[:tool_rule]).to include(web_access: 'deny', local_access: 'ask', background_access: 'deny')
          expect(result[:tool_rule][:configured_access]).to include(local_access: nil, background_access: nil)
        end
      end

      it 'persists the rule to the database' do
        expect { result }.to change { Ai::ToolRule.count }.by(1)
      end

      it 'creates the rule with the correct attributes', :aggregate_failures do
        result

        rule = Ai::ToolRule.find_by(namespace_id: namespace.id, tool_name: 'create_issue')
        expect(rule.web_access).to eq('ask')
        expect(rule.local_access).to be_nil
      end

      context 'when a rule already exists for the tool' do
        let_it_be(:existing_rule) do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
        end

        it 'updates the existing rule' do
          expect { result }.not_to change { Ai::ToolRule.count }
        end

        it 'returns the updated values', :aggregate_failures do
          expect(result[:tool_rule][:web_access]).to eq('ask')
          expect(result[:errors]).to be_empty
        end
      end

      context 'when a first-party rule is left over from duo_cli_first_party_tools being on' do
        before do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'mcp__duo__review', local_access: :deny)
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue', web_access: :allow)
          stub_feature_flags(duo_cli_first_party_tools: false)
        end

        it 'still updates another rule', :aggregate_failures do
          expect(result[:errors]).to be_empty
          expect(Ai::ToolRule.find_by(namespace: namespace, tool_name: 'create_issue').web_access).to eq('ask')
        end
      end

      context 'when background_access is provided' do
        let(:mutation_params) do
          { full_path: namespace.full_path, tool_id: tool_id, background_access: 'deny' }
        end

        it 'persists and returns background_access', :aggregate_failures do
          expect(result[:tool_rule][:background_access]).to eq('deny')
          expect(result[:errors]).to be_empty
          rule = Ai::ToolRule.find_by(namespace_id: namespace.id, tool_name: 'create_issue')
          expect(rule.background_access).to eq('deny')
        end
      end

      context 'when only local_access is provided' do
        let(:web_access) { nil }
        let(:local_access) { 'deny' }

        it 'sets only local_access', :aggregate_failures do
          result

          rule = Ai::ToolRule.find_by(namespace_id: namespace.id, tool_name: 'create_issue')
          expect(rule.web_access).to be_nil
          expect(rule.local_access).to eq('deny')
        end
      end

      it 'returns the configured and default values', :aggregate_failures do
        expect(result[:tool_rule]).to include(
          configured_access: { web_access: 'ask', local_access: nil, background_access: nil,
                               messaging_access: nil },
          default_access: { web_access: 'ask', local_access: 'ask', background_access: 'deny',
                            messaging_access: 'ask' }
        )
      end

      context 'when the namespace opted into background fail-closed' do
        before do
          stub_feature_flags(duo_workflow_background_fail_closed: namespace)
        end

        it 'returns deny as the background default' do
          expect(result[:tool_rule][:default_access]).to include(background_access: 'deny')
        end
      end

      context 'when unsetting access types' do
        let_it_be_with_reload(:existing_rule) do
          create(:ai_tool_rule, namespace: namespace, tool_name: 'create_issue',
            web_access: :deny, local_access: :allow)
        end

        let(:mutation_params) do
          { full_path: namespace.full_path, tool_id: tool_id, unset_access_types: unset_access_types }
        end

        context 'when another access type stays set' do
          let(:unset_access_types) { [:WEB_ACCESS] }

          it 'clears only the unset access type', :aggregate_failures do
            expect(result[:tool_rule][:configured_access]).to include(web_access: nil, local_access: 'allow')
            expect(existing_rule.reload).to have_attributes(web_access: nil, local_access: 'allow')
          end
        end

        context 'when every access type ends up unset' do
          let(:unset_access_types) { %i[WEB_ACCESS LOCAL_ACCESS] }

          it 'deletes the rule', :aggregate_failures do
            expect { result }.to change { Ai::ToolRule.count }.by(-1)
            expect(result[:tool_rule][:configured_access]).to include(web_access: nil, local_access: nil)
            expect(result[:errors]).to be_empty
          end
        end

        context 'when the same access type is also set' do
          let(:mutation_params) do
            { full_path: namespace.full_path, tool_id: tool_id, web_access: 'ask', unset_access_types: [:WEB_ACCESS] }
          end

          it 'returns the service error without changing the rule', :aggregate_failures do
            expect(result[:errors]).to contain_exactly('An access type cannot be both set and unset')
            expect(result[:tool_rule]).to be_nil
            expect(existing_rule.reload.web_access).to eq('deny')
          end
        end
      end

      context 'when the service returns an error' do
        before do
          allow_next_instance_of(::Ai::ToolRules::UpsertService) do |service|
            allow(service).to receive(:execute)
              .and_return(ServiceResponse.error(message: 'rule could not be saved'))
          end
        end

        it 'returns errors in the payload', :aggregate_failures do
          expect(result[:errors]).to include('rule could not be saved')
          expect(result[:tool_rule]).to be_nil
        end
      end

      context 'when project_path is provided' do
        let_it_be(:project) { create(:project, namespace: namespace) }

        let(:mutation_params) do
          {
            full_path: namespace.full_path,
            project_path: project.full_path,
            tool_id: tool_id,
            web_access: web_access
          }
        end

        it 'creates a project-scoped rule', :aggregate_failures do
          result
          rule = Ai::ToolRule.find_by(namespace_id: namespace.id, project_id: project.id, tool_name: 'create_issue')

          expect(rule).to be_present
          expect(rule.web_access).to eq('ask')
        end

        context 'when the namespace rule sets another access type' do
          before do
            create(:ai_tool_rule, namespace: namespace, tool_name: tool_id, web_access: :allow, local_access: :deny)
          end

          it 'returns the namespace value as effective and only the project values as configured',
            :aggregate_failures do
            expect(result[:tool_rule]).to include(web_access: 'ask', local_access: 'deny')
            expect(result[:tool_rule][:configured_access]).to include(web_access: 'ask', local_access: nil)
          end
        end

        it 'does not affect namespace-level rules' do
          result

          expect(Ai::ToolRule.for_namespace(namespace.id).find_by(tool_name: 'create_issue')).to be_nil
        end
      end

      context 'when project_path does not exist' do
        let(:mutation_params) do
          {
            full_path: namespace.full_path,
            project_path: 'non/existent',
            tool_id: tool_id,
            web_access: web_access
          }
        end

        it 'returns ResourceNotAvailable' do
          expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end

      context 'when project does not belong to namespace' do
        let_it_be(:other_namespace) { create(:group) }
        let_it_be(:other_project) { create(:project, namespace: other_namespace) }

        let(:mutation_params) do
          {
            full_path: namespace.full_path,
            project_path: other_project.full_path,
            tool_id: tool_id,
            web_access: web_access
          }
        end

        it 'returns ResourceNotAvailable' do
          expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end
    end
  end
end
