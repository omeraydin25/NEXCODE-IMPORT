# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Secrets Manager mutations resolving the entitlement for foreign namespaces',
  feature_category: :secrets_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:groups) { create_list(:group, 6, :public) }
  let_it_be(:projects) { groups.map { |group| create(:project, :public, group: group) } }

  let(:principal) { 'principal: { type: USER, id: 1 }' }

  # Every mutation that includes `EnforcesWriteEntitlement` and resolves a path
  # argument. `projectSecretCreateFromLeakedToken` is covered separately below.
  let(:group_mutations) do
    {
      groupSecretCreate: 'name: "S", secret: "v", environment: "*", protected: false',
      groupSecretUpdate: 'name: "S", metadataCas: 1',
      groupSecretsManagerInitialize: '',
      groupSecretsManagerDeprovision: '',
      groupSecretsPermissionUpdate: "#{principal}, actions: [READ]",
      groupSecretsPermissionDelete: principal
    }
  end

  let(:project_mutations) do
    {
      projectSecretCreate: 'name: "S", secret: "v", environment: "*", branch: "*"',
      projectSecretUpdate: 'name: "S", metadataCas: 1',
      projectSecretsManagerInitialize: '',
      projectSecretsManagerDeprovision: '',
      projectSecretsPermissionUpdate: "#{principal}, actions: [READ]",
      projectSecretsPermissionDelete: principal
    }
  end

  # One request aliasing every mutation against foreign namespaces. Group and
  # project mutation `i` share root `groups[i]`. `Entitlement.for` is stubbed,
  # so this counts calls, not CustomersDot requests.
  let(:query) do
    aliased = group_mutations.each_with_index.map do |(name, args), i|
      aliased_mutation(name, i, %(groupPath: "#{groups[i].full_path}"), args)
    end

    aliased += project_mutations.each_with_index.map do |(name, args), i|
      aliased_mutation(name, i, %(projectPath: "#{projects[i].full_path}"), args)
    end

    "mutation { #{aliased.join("\n")} }"
  end

  let(:mutation_count) { group_mutations.size + project_mutations.size }

  def aliased_mutation(name, index, path_arg, args)
    input = [path_arg, args.presence].compact.join(', ')

    "#{name}#{index}: #{name}(input: { #{input} }) { errors }"
  end

  subject(:post_aliased_mutations) { post_graphql(query, current_user: current_user) }

  before do
    stub_licensed_features(native_secrets_management: true)
    enroll_instance_in_secrets_manager
    stub_secrets_manager_entitlement(state: :ineligible)
    # Twelve aliased mutations in one request, each loading its own namespace.
    allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(150)
  end

  it 'makes no entitlement lookups and fails each mutation as not found', :aggregate_failures do
    post_aliased_mutations

    expect(SecretsManagement::Entitlement).not_to have_received(:for)
    expect(graphql_errors.size).to eq(mutation_count)
    expect(graphql_errors.pluck('message'))
      .to all(eq(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR))
  end

  # Resolves the namespace through `vulnerabilityId`, not a path argument.
  describe 'projectSecretCreateFromLeakedToken' do
    let_it_be(:foreign_project) { create(:project, group: create(:group)) }
    let_it_be(:vulnerability) { create(:vulnerability, project: foreign_project, report_type: :secret_detection) }

    let(:query) do
      <<~GQL
        mutation { projectSecretCreateFromLeakedToken(input: {
          vulnerabilityId: "#{vulnerability.to_global_id}", name: "S"
        }) { errors } }
      GQL
    end

    before do
      stub_licensed_features(native_secrets_management: true, security_dashboard: true, custom_roles: true)
    end

    shared_examples 'a denied leaked-token rotation without an entitlement lookup' do
      it 'makes no entitlement lookup and fails as not found', :aggregate_failures do
        post_aliased_mutations

        expect(SecretsManagement::Entitlement).not_to have_received(:for)
        expect(graphql_errors.pluck('message'))
          .to contain_exactly(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      end
    end

    context 'when the current user cannot read the vulnerability' do
      it_behaves_like 'a denied leaked-token rotation without an entitlement lookup'
    end

    # Reading the vulnerability resolves its project, so only the status check prevents the lookup.
    context 'when the current user can read the vulnerability but not the Secrets Manager status' do
      before_all do
        role = create(:member_role, :guest, :read_vulnerability, namespace: foreign_project.group)
        create(:project_member, :guest, user: current_user, source: foreign_project, member_role: role)
      end

      it_behaves_like 'a denied leaked-token rotation without an entitlement lookup'
    end
  end

  context 'when the current user can read the Secrets Manager status' do
    before_all do
      projects.first.add_developer(current_user)
    end

    let(:query) do
      <<~GQL
        mutation { projectSecretCreate(input: {
          projectPath: "#{projects.first.full_path}", name: "S", secret: "v", environment: "*", branch: "*"
        }) { errors reason } }
      GQL
    end

    it 'still returns the structured denial reason' do
      post_aliased_mutations

      expect(graphql_data_at(:project_secret_create, :reason)).to eq('INELIGIBLE')
    end
  end
end
