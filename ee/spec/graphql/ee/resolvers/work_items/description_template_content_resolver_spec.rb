# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting a WorkItem description template and content', type: :request, feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:subgroup) { create(:group, :private, parent: group) }
  let_it_be(:current_user) { create(:user) }
  let(:expected_graphql_data) { graphql_data['workItemDescriptionTemplateContent'] }

  context 'when the user does not have explicit access to the project of the template' do
    let_it_be(:without_explicit_access_project) do
      create(:project,
        :private,
        :custom_repo,
        files: { ".gitlab/issue_templates/without_explicit_access_template.md" => "some content" },
        group: subgroup)
    end

    context 'when the project is set as the instance level template repository' do
      before do
        stub_application_setting(file_template_project: without_explicit_access_project)
        stub_licensed_features(custom_file_templates: true)
      end

      let(:query) do
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: {
            projectId: without_explicit_access_project.id,
            name: "without_explicit_access_template"
          } })
      end

      it 'allows the user to read the template' do
        post_graphql(query, current_user: current_user)

        expect(expected_graphql_data["projectId"]).to eq(without_explicit_access_project.id.to_s)
        expect(expected_graphql_data["name"]).to eq("without_explicit_access_template")
        expect(expected_graphql_data["content"]).to eq("some content")

        expect(response).to have_gitlab_http_status(:ok)
        expect(graphql_errors).to be_nil
      end
    end

    context 'when from_namespace is passed' do
      before do
        stub_licensed_features(custom_file_templates_for_namespace: true)
      end

      def query_with_from_namespace(from_namespace)
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: {
            projectId: without_explicit_access_project.id,
            name: "without_explicit_access_template",
            from_namespace: from_namespace.full_path
          } })
      end

      context 'as a project' do
        let_it_be(:project_with_access) { create(:project, developers: current_user, group: subgroup) }

        context "when no ancestor of from_namespace has the template repository project as the template's project" do
          it 'does not allow the user to read the template' do
            post_graphql(query_with_from_namespace(project_with_access), current_user: current_user)

            expect(expected_graphql_data).to be_nil
          end
        end

        context "when any ancestor of from_namespace has the template repository project as the template's project" do
          before do
            create(:namespace_template_setting, namespace: subgroup,
              file_template_project_id: without_explicit_access_project.id)
          end

          context 'when the user has access to from_namespace' do
            it 'allows the user to read the template' do
              post_graphql(query_with_from_namespace(project_with_access), current_user: current_user)

              # Since one of the ancestors of project_with_access has without_explicit_access_project set as the
              # template repository, we allow the user to read the template
              expect(expected_graphql_data["projectId"]).to eq(without_explicit_access_project.id.to_s)
              expect(expected_graphql_data["name"]).to eq("without_explicit_access_template")
              expect(expected_graphql_data["content"]).to eq("some content")

              expect(response).to have_gitlab_http_status(:ok)
              expect(graphql_errors).to be_nil
            end
          end

          context 'when the user does not have access to from_namespace' do
            let_it_be(:project_without_access) { create(:project, group: subgroup) }

            it 'does not allow the user to read the template' do
              post_graphql(query_with_from_namespace(project_without_access), current_user: current_user)

              expect(expected_graphql_data).to be_nil
            end
          end
        end
      end

      context 'as a group' do
        context "when no ancestor of from_namespace has the template repository project as the template's project" do
          it 'does not allow the user to read the template' do
            post_graphql(query_with_from_namespace(subgroup), current_user: current_user)

            expect(expected_graphql_data).to be_nil
          end
        end

        context "when any ancestor of from_namespace has the template repository project as the template's project" do
          before do
            create(:namespace_template_setting, namespace: group,
              file_template_project_id: without_explicit_access_project.id)
          end

          context 'when the user has access to from_namespace' do
            before_all do
              subgroup.add_developer(current_user)
            end

            it 'allows the user to read the template' do
              post_graphql(query_with_from_namespace(subgroup), current_user: current_user)

              # Since one of the ancestors of subgroup has without_explicit_access_project set as the template
              # repository, we allow the user to read the template
              expect(expected_graphql_data["projectId"]).to eq(without_explicit_access_project.id.to_s)
              expect(expected_graphql_data["name"]).to eq("without_explicit_access_template")
              expect(expected_graphql_data["content"]).to eq("some content")

              expect(response).to have_gitlab_http_status(:ok)
              expect(graphql_errors).to be_nil
            end
          end

          context 'when the user does not have access to from_namespace' do
            it 'does not allow the user to read the template' do
              post_graphql(query_with_from_namespace(subgroup), current_user: current_user)

              expect(expected_graphql_data).to be_nil
            end
          end
        end
      end
    end
  end

  context 'when the user has explicit access to the project' do
    let_it_be(:with_explicit_access_project) do
      create(:project,
        :private,
        :custom_repo,
        files: { ".gitlab/issue_templates/with_explicit_access_template.md" => "template content" },
        developers: current_user)
    end

    let(:query) do
      graphql_query_for(:workItemDescriptionTemplateContent,
        { templateContentInput: {
          projectId: with_explicit_access_project.id,
          name: "with_explicit_access_template"
        } })
    end

    it 'allows the user to read the template' do
      post_graphql(query, current_user: current_user)

      expect(expected_graphql_data["projectId"]).to eq(with_explicit_access_project.id.to_s)
      expect(expected_graphql_data["name"]).to eq("with_explicit_access_template")
      expect(expected_graphql_data["content"]).to eq("template content")

      expect(response).to have_gitlab_http_status(:ok)
      expect(graphql_errors).to be_nil
    end
  end

  context 'when the project is public' do
    let_it_be(:public_project) do
      create(:project,
        :public,
        :custom_repo,
        files: { ".gitlab/issue_templates/public_template.md" => "public content" })
    end

    let(:query) do
      graphql_query_for(:workItemDescriptionTemplateContent,
        { templateContentInput: {
          projectId: public_project.id,
          name: "public_template"
        } })
    end

    it 'allows the user to read the template' do
      post_graphql(query, current_user: current_user)

      expect(expected_graphql_data["projectId"]).to eq(public_project.id.to_s)
      expect(expected_graphql_data["name"]).to eq("public_template")
      expect(expected_graphql_data["content"]).to eq("public content")

      expect(response).to have_gitlab_http_status(:ok)
      expect(graphql_errors).to be_nil
    end
  end

  context 'when requesting the Settings Default template' do
    let_it_be(:project_with_default_template) do
      create(:project, :private, developers: current_user, issues_template: "Default template content")
    end

    let(:query) do
      graphql_query_for(:workItemDescriptionTemplateContent,
        { templateContentInput: {
          projectId: project_with_default_template.id,
          name: "Default (Project Settings)"
        } })
    end

    context 'when the project has an issues_template' do
      context 'when the user has access to the project' do
        it 'returns the Settings Default template' do
          post_graphql(query, current_user: current_user)

          expect(expected_graphql_data).to match(
            "projectId" => project_with_default_template.id.to_s,
            "name" => "Default (Project Settings)",
            "content" => "Default template content",
            "category" => "Project Templates"
          )

          expect(response).to have_gitlab_http_status(:ok)
          expect(graphql_errors).to be_nil
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL', :read_template do
          let(:user) { current_user }
          let(:boundary_object) { project_with_default_template }
          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
        end
      end

      context 'when the user does not have access to the project' do
        let_it_be(:project_without_access) do
          create(:project, :private, issues_template: "Private default template content")
        end

        let(:query_without_access) do
          graphql_query_for(:workItemDescriptionTemplateContent,
            { templateContentInput: {
              projectId: project_without_access.id,
              name: "Default (Project Settings)"
            } })
        end

        it 'does not allow the user to read the template' do
          post_graphql(query_without_access, current_user: current_user)

          expect(expected_graphql_data).to be_nil
        end
      end
    end

    context 'when the project does not have an issues_template' do
      let_it_be(:project_without_template) do
        create(:project, :private, developers: current_user)
      end

      let(:query_without_template) do
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: {
            projectId: project_without_template.id,
            name: "Default (Project Settings)"
          } })
      end

      it 'returns nil' do
        post_graphql(query_without_template, current_user: current_user)

        expect(expected_graphql_data).to be_nil
      end
    end

    context 'when the project does not exist' do
      let(:query_non_existent_project) do
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: {
            projectId: non_existing_record_id,
            name: "Default (Project Settings)"
          } })
      end

      it 'returns nil' do
        post_graphql(query_non_existent_project, current_user: current_user)

        expect(expected_graphql_data).to be_nil
      end
    end
  end

  describe 'granular token authorization' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:used_group) { create(:group, :private, developers: current_user) }

    let_it_be(:used_project) do
      create(:project, :private, :custom_repo, group: used_group,
        files: { '.gitlab/issue_templates/template.md' => 'own content' })
    end

    let_it_be(:group_holder) do
      create(:project, :private, :custom_repo, group: used_group,
        files: { '.gitlab/issue_templates/template.md' => 'group content' })
    end

    let_it_be(:instance_holder) do
      create(:project, :private, :custom_repo,
        files: { '.gitlab/issue_templates/template.md' => 'instance content' })
    end

    let_it_be(:other_project) do
      create(:project, :private, :custom_repo, developers: current_user,
        files: { '.gitlab/issue_templates/template.md' => 'other content' })
    end

    let_it_be(:template_setting) do
      create(:namespace_template_setting, namespace: used_group, file_template_project_id: group_holder.id)
    end

    let(:user) { current_user }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:query) do
      graphql_query_for(:workItemDescriptionTemplateContent,
        { templateContentInput: { projectId: holder.id, name: 'template', fromNamespace: from.full_path } },
        'content')
    end

    before do
      stub_licensed_features(custom_file_templates: true, custom_file_templates_for_namespace: true)
      stub_application_setting(file_template_project: instance_holder)
    end

    context 'with an instance template read from a project' do
      let(:holder) { instance_holder }
      let(:from) { used_project }
      let(:boundary_object) { used_project }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_template
    end

    context 'with a template inherited by a group' do
      let(:holder) { group_holder }
      let(:from) { used_group }
      let(:boundary_object) { used_group }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_template
    end

    where(:holder, :from, :token_boundary, :content) do
      ref(:instance_holder) | ref(:used_project) | ref(:used_project)    | 'instance content'
      ref(:instance_holder) | ref(:used_project) | ref(:instance_holder) | nil
      ref(:instance_holder) | ref(:used_project) | ref(:other_project)   | nil
      ref(:group_holder)    | ref(:used_project) | ref(:used_project)    | 'group content'
      ref(:group_holder)    | ref(:used_project) | ref(:group_holder)    | nil
      ref(:group_holder)    | ref(:used_group)   | ref(:used_group)      | 'group content'
      ref(:used_project)    | ref(:used_project) | ref(:used_project)    | 'own content'
      ref(:other_project)   | ref(:used_project) | ref(:used_project)    | nil
      ref(:other_project)   | ref(:used_project) | ref(:other_project)   | 'other content'
    end

    def read_template_pat_on(boundary_object)
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_template).name])
    end

    with_them do
      let(:pat) { read_template_pat_on(token_boundary) }

      it 'returns the content only through the namespace the user is checked on', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(graphql_data_at(:workItemDescriptionTemplateContent, :content)).to eq(content)
      end
    end

    context 'with an instance template and no fromNamespace' do
      let(:query) do
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: { projectId: instance_holder.id, name: 'template' } }, 'content')
      end

      where(:token_boundary, :content) do
        ref(:instance_holder) | 'instance content'
        ref(:used_project)    | nil
      end

      with_them do
        let(:pat) { read_template_pat_on(token_boundary) }

        it 'checks the token on the project that holds the template', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(graphql_data_at(:workItemDescriptionTemplateContent, :content)).to eq(content)
        end
      end
    end

    context 'with an instance template and a fromNamespace that names no namespace' do
      let_it_be(:unreadable_group) { create(:group, :private) }

      let(:pat) { read_template_pat_on(instance_holder) }

      def content_query(from_namespace)
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: { projectId: instance_holder.id, name: 'template', fromNamespace: from_namespace } },
          'content')
      end

      it 'refuses the token as for a namespace the user cannot read', :aggregate_failures do
        post_graphql(content_query(unreadable_group.full_path), token: { personal_access_token: pat })
        unreadable_answer = json_response

        post_graphql(content_query('no-such-group/no-such-project'), token: { personal_access_token: pat })

        expect(unreadable_answer['data']).to eq('workItemDescriptionTemplateContent' => nil)
        expect(json_response).to eq(unreadable_answer)
      end
    end

    context 'with the settings default template of a template project inherited by a subgroup' do
      let_it_be(:parent_group) { create(:group, :private) }
      let_it_be(:inheriting_subgroup) { create(:group, :private, parent: parent_group, developers: current_user) }
      let_it_be(:unreadable_subgroup) { create(:group, :private, parent: parent_group) }
      let_it_be(:unrelated_group) { create(:group, :private, developers: current_user) }

      let_it_be(:default_holder) do
        create(:project, :private, group: parent_group, developers: current_user, issues_template: 'default content')
      end

      let_it_be(:default_setting) do
        create(:namespace_template_setting, namespace: parent_group, file_template_project_id: default_holder.id)
      end

      let(:query) do
        graphql_query_for(:workItemDescriptionTemplateContent,
          { templateContentInput: {
            projectId: default_holder.id, name: 'Default (Project Settings)', fromNamespace: from.full_path
          } },
          'content')
      end

      context 'when read from the subgroup' do
        let(:from) { inheriting_subgroup }
        let(:boundary_object) { inheriting_subgroup }

        it_behaves_like 'authorizing granular token permissions for GraphQL', :read_template
      end

      where(:from, :token_boundary, :content) do
        ref(:inheriting_subgroup) | ref(:inheriting_subgroup) | 'default content'
        ref(:inheriting_subgroup) | ref(:default_holder)      | nil
        ref(:inheriting_subgroup) | ref(:unrelated_group)     | nil
        ref(:unrelated_group)     | ref(:unrelated_group)     | nil
        ref(:unrelated_group)     | ref(:default_holder)      | 'default content'
        ref(:unreadable_subgroup) | ref(:unreadable_subgroup) | nil
        ref(:unreadable_subgroup) | ref(:default_holder)      | 'default content'
      end

      with_them do
        let(:pat) { read_template_pat_on(token_boundary) }

        it 'returns the content only through the namespace the template is inherited by', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(graphql_data_at(:workItemDescriptionTemplateContent, :content)).to eq(content)
        end
      end
    end
  end
end
