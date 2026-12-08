# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Security policies read with a fine-grained token', feature_category: :security_policy_management do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:policy_management_project) { create(:project, :repository, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: group) }
  let_it_be(:commit) { create(:commit, committed_date: Time.zone.now) }

  let_it_be(:approval_action) do
    { type: 'require_approval', approvals_required: 1, group_approvers_ids: [group.id], role_approvers: %w[developer] }
  end

  let_it_be(:policy_yaml) do
    build(:orchestration_policy_yaml,
      scan_execution_policy: [build(:scan_execution_policy)],
      approval_policy: [build(:approval_policy, actions: [approval_action])],
      pipeline_execution_policy: [build(:pipeline_execution_policy)],
      pipeline_execution_schedule_policy: [build(:pipeline_execution_schedule_policy)],
      vulnerability_management_policy: [build(:vulnerability_management_policy)],
      dependency_firewall_policy: [build(:dependency_firewall_policy)])
  end

  let_it_be(:project_policy_configuration) do
    create(:security_orchestration_policy_configuration,
      project: project, security_policy_management_project: policy_management_project)
  end

  let_it_be(:group_policy_configuration) do
    create(:security_orchestration_policy_configuration, :namespace,
      namespace: group, security_policy_management_project: policy_management_project)
  end

  let(:query) do
    <<~QUERY
      query($fullPath: ID!) {
        #{container}(fullPath: $fullPath) {
          name
          #{field} { nodes { #{node_fields} } }
        }
      }
    QUERY
  end

  let(:request) do
    post_graphql(query, token: { personal_access_token: pat }, variables: { fullPath: boundary_object.full_path })
  end

  let(:parent_data_path) { [container, :name] }
  let(:field_data_path) { [container, field] }
  let(:skipped_data_path) { [container, field, :nodes, 0, *node_path] }

  before do
    stub_licensed_features(security_orchestration_policies: true)
    allow_next_instance_of(Repository) do |repository|
      allow(repository).to receive_messages(blob_data_at: policy_yaml, last_commit_for_path: commit)
    end
  end

  describe 'the policy lists of a project' do
    let(:container) { :project }
    let(:boundary_object) { project }

    where(:field, :node_fields, :node_path) do
      :scanExecutionPolicies             | 'name'                                 | [:name]
      :scanExecutionPolicies             | 'source { __typename }'                | [:source, :__typename]
      :scanExecutionPolicies             | 'policyScope { matchMode }'            | [:policyScope, :matchMode]
      :scanResultPolicies                | 'name'                                 | [:name]
      :approvalPolicies                  | 'name'                                 | [:name]
      :approvalPolicies                  | 'actionApprovers { roles }'            | [:actionApprovers, 0, :roles]
      :approvalPolicies                  | 'actionApprovers { allGroups { id } }' |
        [:actionApprovers, 0, :allGroups, 0, :id]
      :approvalPolicies                  | 'allGroupApprovers { id }'             | [:allGroupApprovers, 0, :id]
      :pipelineExecutionPolicies         | 'name'                                 | [:name]
      :pipelineExecutionSchedulePolicies | 'name'                                 | [:name]
      :vulnerabilityManagementPolicies   | 'name'                                 | [:name]
      :securityPolicies                  | 'name'                                 | [:name]
      :securityPolicies                  | 'policyAttributes { __typename }'      | [:policyAttributes, :__typename]
    end

    with_them do
      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_security_policy]

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_security_policy]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project
    end
  end

  describe 'the policy lists of a group, read through the namespace' do
    let(:container) { :namespace }
    let(:boundary_object) { group }

    where(:field, :node_fields, :node_path) do
      :scanExecutionPolicies             | 'name' | [:name]
      :scanResultPolicies                | 'name' | [:name]
      :approvalPolicies                  | 'name' | [:name]
      :pipelineExecutionPolicies         | 'name' | [:name]
      :pipelineExecutionSchedulePolicies | 'name' | [:name]
      :vulnerabilityManagementPolicies   | 'name' | [:name]
      :securityPolicies                  | 'name' | [:name]
    end

    with_them do
      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_namespace, :read_security_policy]

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_security_policy]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace
    end
  end

  describe 'the policy lists of a group, read through the group' do
    let(:container) { :group }
    let(:boundary_object) { group }
    let(:field) { :approvalPolicies }
    let(:node_fields) { 'name' }
    let(:node_path) { [:name] }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_security_policy]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group
  end

  describe 'the dependency firewall policy attributes of a project policy' do
    let(:container) { :project }
    let(:boundary_object) { project }
    let(:field) { :securityPolicies }
    let(:node_path) { [:policyAttributes, :source, :__typename] }

    let(:query) do
      <<~QUERY
        query($fullPath: ID!) {
          project(fullPath: $fullPath) {
            name
            securityPolicies(type: DEPENDENCY_FIREWALL_POLICY) {
              nodes { policyAttributes { ... on DependencyFirewallPolicyAttributesType { source { __typename } } } }
            }
          }
        }
      QUERY
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_security_policy]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project
  end

  describe 'the policy lists of a project, read through its project namespace' do
    let(:container) { :namespace }
    let(:boundary_object) { project }
    let(:node_fields) { 'name' }
    let(:node_path) { [:name] }

    let(:query) do
      <<~QUERY
        query($fullPath: ID!) {
          namespace(fullPath: $fullPath) {
            name
            #{field}(relationship: INHERITED) { nodes { #{node_fields} } }
          }
        }
      QUERY
    end

    where(field: %i[scanExecutionPolicies scanResultPolicies approvalPolicies pipelineExecutionPolicies
      pipelineExecutionSchedulePolicies vulnerabilityManagementPolicies securityPolicies])

    with_them do
      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_security_policy]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace
    end
  end
end
