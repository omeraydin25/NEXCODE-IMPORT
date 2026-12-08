# frozen_string_literal: true

RSpec.shared_examples 'a security finding mutation with an optional project path' do |permission|
  let_it_be(:other_project) { create(:project, maintainers: user) }

  let(:granted_assignable) { ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name }
  let(:legacy_pat) { create(:personal_access_token, user: user, scopes: %w[api]) }

  def granular_pat_for(project)
    create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: [granted_assignable])
  end

  def post_with_token(token, input)
    post_graphql_mutation(graphql_mutation(mutation_name, input, 'errors'), token: { personal_access_token: token })
  end

  context 'without a project path' do
    it 'refuses a fine-grained token and leaves the finding unchanged', :aggregate_failures do
      expect { post_with_token(granular_pat_for(boundary_object), input_without_path) }
        .not_to change { observed_state }

      expect_graphql_errors_to_include(::Authz::Tokens::AuthorizeGranularScopesService::NOT_FOUND_MESSAGE)
      expect(graphql_mutation_response(mutation_name)).to be_nil
    end

    it 'accepts a legacy token', :aggregate_failures do
      expect { post_with_token(legacy_pat, input_without_path) }.to change { observed_state }

      expect_graphql_errors_to_be_empty
      expect(graphql_mutation_response(mutation_name)['errors']).to be_empty
    end
  end

  context 'with the path of another project' do
    it 'does not find the finding', :aggregate_failures do
      input = input_without_path.merge(project_path: other_project.full_path)

      expect { post_with_token(granular_pat_for(other_project), input) }.not_to change { observed_state }

      expect_graphql_errors_to_include(::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      expect(graphql_mutation_response(mutation_name)).to be_nil
    end
  end

  context 'with a path that matches no project' do
    it 'does not find the finding', :aggregate_failures do
      input = input_without_path.merge(project_path: "#{boundary_object.full_path}-unknown")

      expect { post_with_token(legacy_pat, input) }.not_to change { observed_state }

      expect_graphql_errors_to_include(::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      expect(graphql_mutation_response(mutation_name)).to be_nil
    end
  end
end
