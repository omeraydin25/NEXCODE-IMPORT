# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting work item description templates', feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, owners: user) }

  let_it_be(:project) do
    create(:project, :private, :custom_repo, group: group,
      files: { '.gitlab/issue_templates/project_template.md' => 'project template content' })
  end

  let_it_be(:template_project) do
    create(:project, :private, :custom_repo, group: group, issues_template: 'default template content',
      files: { '.gitlab/issue_templates/group_template.md' => 'group template content' })
  end

  let_it_be(:instance_template_project) do
    create(:project, :private, :custom_repo,
      files: { '.gitlab/issue_templates/instance_template.md' => 'instance template content' })
  end

  let_it_be(:template_setting) do
    create(:namespace_template_setting, namespace: group, file_template_project_id: template_project.id)
  end

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  let(:templates) { graphql_data_at(:namespace, :workItemDescriptionTemplates, :nodes).compact }
  let(:query) do
    graphql_query_for(:namespace, { fullPath: namespace.full_path },
      'id workItemDescriptionTemplates { nodes { name projectId } }')
  end

  let(:inherited_templates) do
    [
      { 'name' => 'group_template', 'projectId' => template_project.id.to_s },
      { 'name' => 'instance_template', 'projectId' => instance_template_project.id.to_s }
    ]
  end

  before do
    stub_licensed_features(custom_file_templates: true, custom_file_templates_for_namespace: true)
    stub_application_setting(file_template_project: instance_template_project)
  end

  def granular_pat_for(boundary_object, permissions, additional_scopes: [])
    create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
      permissions: assignables_for(permissions), additional_scopes: additional_scopes)
  end

  def assignables_for(permissions)
    permissions.map do |permission|
      ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
    end
  end

  def holder_project_scopes
    [template_project, instance_template_project].map do |holder|
      { boundary: ::Authz::Boundary.for(holder), permissions: assignables_for([:read_template]) }
    end
  end

  describe 'granular token authorization' do
    context 'when the namespace is a group' do
      let(:namespace) { group }
      let(:boundary_object) { group }

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_namespace, :read_template]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
        let(:parent_data_path) { %i[namespace id] }
        let(:field_data_path) { %i[namespace workItemDescriptionTemplates] }
      end

      context 'when the token holds read_template on the group' do
        let(:pat) { granular_pat_for(group, %i[read_namespace read_template]) }

        it 'returns the templates of the group template project and of the instance', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(templates).to match_array(
            [{ 'name' => 'Default (Project Settings)', 'projectId' => template_project.id.to_s }] +
              inherited_templates
          )
        end
      end

      context 'when the token holds read_template only on the projects holding the templates' do
        let(:pat) { granular_pat_for(group, [:read_namespace], additional_scopes: holder_project_scopes) }

        it 'returns no templates', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:namespace, :id)).to eq(group.to_global_id.to_s)
          expect(templates).to be_empty
        end
      end
    end

    context 'when the namespace is a project that inherits the templates of the group and the instance' do
      let(:namespace) { project.project_namespace }
      let(:boundary_object) { project }

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_namespace, :read_template]

      context 'when the token holds read_template on the project' do
        let(:pat) { granular_pat_for(project, %i[read_namespace read_template]) }

        it 'returns the templates of the project and the inherited ones', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(templates).to match_array(
            [{ 'name' => 'project_template', 'projectId' => project.id.to_s }] + inherited_templates
          )
        end

        it 'returns the instance template although the user is not a member of its project', :aggregate_failures do
          request

          expect(instance_template_project.team.member?(user)).to be(false)
          expect(templates).to include(
            { 'name' => 'instance_template', 'projectId' => instance_template_project.id.to_s }
          )
        end
      end

      context 'when the token holds read_template only on the projects holding the inherited templates' do
        let(:pat) { granular_pat_for(project, [:read_namespace], additional_scopes: holder_project_scopes) }

        it 'returns no templates', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:namespace, :id)).to eq(project.project_namespace.to_global_id.to_s)
          expect(templates).to be_empty
        end
      end
    end

    context 'when the namespace is the project whose settings hold the default template' do
      let(:namespace) { template_project.project_namespace }
      let(:boundary_object) { template_project }

      context 'when the token holds read_template on the project' do
        let(:pat) { granular_pat_for(template_project, %i[read_namespace read_template]) }

        it 'returns the default template of the project settings', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(templates).to include({ 'name' => 'Default (Project Settings)',
                                         'projectId' => template_project.id.to_s })
        end
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
        let(:parent_data_path) { %i[namespace id] }
        let(:field_data_path) { %i[namespace workItemDescriptionTemplates] }
      end
    end
  end
end
