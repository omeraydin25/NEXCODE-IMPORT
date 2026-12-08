# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projectSecretsManager.ciVariablesSecretsMigration', :gitlab_secrets_manager,
  feature_category: :secrets_management do
  include GraphqlHelpers
  include ReactiveCachingHelpers

  let_it_be_with_reload(:project) { create(:project, group: create(:group)) }
  let_it_be(:owner) { create(:user, owner_of: project) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }

  let(:secrets_manager) { create(:project_secrets_manager, project: project) }
  let(:current_user) { maintainer }

  let(:fields) do
    <<~GRAPHQL
      scanStatus
      scannedAt
      potentialSecrets {
        count
        nodes {
          variable { key environmentScope }
          reasons { kind ruleId title }
        }
      }
    GRAPHQL
  end

  let(:query) { migration_query(project) }
  let(:migration) { graphql_data_at(:project_secrets_manager, :ci_variables_secrets_migration) }

  before do
    provision_project_secrets_manager(secrets_manager, owner)

    create_token_variable(project, 'DEPLOY_TOKEN')
    create(:ci_variable, project: project, key: 'DB_PASSWORD', masked: true, value: 'Summer2024Prod')
    create(:ci_variable, project: project, key: 'API_PASSWORD', masked: true, hidden: true, value: 'Winter2024Prod')
    create(:ci_variable, project: project, key: 'NODE_ENV', value: 'production')
  end

  # @note Built at runtime so no token-shaped literal is committed.
  # @param target [Project]
  # @param key [String]
  # @return [Ci::Variable]
  def create_token_variable(target, key)
    create(:ci_variable, project: target, key: key, value: "glpat-#{SecureRandom.alphanumeric(20)}")
  end

  def migration_query(target)
    graphql_query_for(:project_secrets_manager, { project_path: target.full_path },
      query_graphql_field(:ci_variables_secrets_migration, {}, fields))
  end

  def aliased_migration_field(target, field_alias)
    field = query_graphql_field(:project_secrets_manager, { project_path: target.full_path },
      query_graphql_field(:ci_variables_secrets_migration, {}, fields))

    "#{field_alias}: #{field}"
  end

  def keys_and_reasons(field_alias)
    graphql_data.dig(field_alias, 'ciVariablesSecretsMigration', 'potentialSecrets', 'nodes').map do |node|
      [node.dig('variable', 'key'), node['reasons'].pluck('kind')]
    end
  end

  def run_scan
    allow_next_instance_of(SecretsManagement::CiVariablesMigration::VariableScanService) do |service|
      synchronous_reactive_cache(service)
    end
  end

  it 'reports the scan and lists masked and hidden variables while scanning', :aggregate_failures do
    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(migration).to include('scanStatus' => 'SCANNING', 'scannedAt' => nil)
    expect(migration.dig('potentialSecrets', 'nodes')).to contain_exactly(
      {
        'variable' => { 'key' => 'DB_PASSWORD', 'environmentScope' => '*' },
        'reasons' => [{ 'kind' => 'MASKED', 'ruleId' => nil, 'title' => nil }]
      },
      {
        'variable' => { 'key' => 'API_PASSWORD', 'environmentScope' => '*' },
        'reasons' => [{ 'kind' => 'HIDDEN', 'ruleId' => nil, 'title' => nil }]
      }
    )
  end

  context 'when the scan finished' do
    before do
      run_scan
    end

    it 'also returns the variables a rule matched, with their reasons', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(migration['scanStatus']).to eq('FINISHED')
      expect(migration['scannedAt']).to be_present
      expect(migration.dig('potentialSecrets', 'count')).to eq(3)
      expect(migration.dig('potentialSecrets', 'nodes')).to contain_exactly(
        {
          'variable' => { 'key' => 'DEPLOY_TOKEN', 'environmentScope' => '*' },
          'reasons' => [{ 'kind' => 'SECRET_DETECTION_RULE', 'ruleId' => 'gitlab_personal_access_token',
                          'title' => 'GitLab personal access token' }]
        },
        {
          'variable' => { 'key' => 'DB_PASSWORD', 'environmentScope' => '*' },
          'reasons' => [{ 'kind' => 'MASKED', 'ruleId' => nil, 'title' => nil }]
        },
        {
          'variable' => { 'key' => 'API_PASSWORD', 'environmentScope' => '*' },
          'reasons' => [{ 'kind' => 'HIDDEN', 'ruleId' => nil, 'title' => nil }]
        }
      )
    end

    it 'avoids N+1 queries', :aggregate_failures do
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

      create_token_variable(project, 'SLACK_TOKEN')
      create(:ci_variable, project: project, key: 'SMTP_PASSWORD', masked: true, hidden: true, value: 'Autumn2024Prod')

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
      expect(migration.dig('potentialSecrets', 'count')).to eq(5)
    end

    it 'gives each project its own candidates when one query asks for two projects', :aggregate_failures do
      other_project = create(:project, group: project.group)
      other_project.add_owner(owner)
      provision_project_secrets_manager(create(:project_secrets_manager, project: other_project), owner)
      create_token_variable(other_project, 'OTHER_TOKEN')

      post_graphql(
        "{ #{aliased_migration_field(project, 'first')} #{aliased_migration_field(other_project, 'second')} }",
        current_user: owner
      )

      expect(keys_and_reasons('first')).to contain_exactly(
        ['DEPLOY_TOKEN', ['SECRET_DETECTION_RULE']], ['DB_PASSWORD', ['MASKED']], ['API_PASSWORD', ['HIDDEN']]
      )
      expect(keys_and_reasons('second')).to contain_exactly(['OTHER_TOKEN', ['SECRET_DETECTION_RULE']])
    end
  end

  context 'when the scan failed' do
    before do
      allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
        allow(scanner).to receive(:scan)
          .and_raise(SecretsManagement::CiVariablesMigration::CiVariableScanner::ScanError)
      end

      run_scan
    end

    it 'returns only masked and hidden variables', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(migration['scanStatus']).to eq('FAILED')
      expect(migration.dig('potentialSecrets', 'nodes').map { |node| node.dig('variable', 'key') })
        .to contain_exactly('DB_PASSWORD', 'API_PASSWORD')
    end
  end

  context 'with the candidate fields' do
    let(:fields) do
      <<~GRAPHQL
        branchOptions
        potentialSecrets {
          count
          nodes {
            variable { key }
            defaultBranch
          }
        }
      GRAPHQL
    end

    let(:nodes) { migration.dig('potentialSecrets', 'nodes') }

    before do
      create(:protected_branch, project: project, name: 'release')
      create(:protected_branch, project: project, name: 'main')
      create(:ci_variable, :protected, project: project, key: 'PROD_PASSWORD', masked: true, value: 'Spring2024Prod',
        environment_scope: 'production')
      create(:ci_variable, project: project, key: 'REVIEW_PASSWORD', masked: true, value: 'Review2024Prod',
        environment_scope: 'review/*')
    end

    it "lists the branch options and each candidate's default branch, leaving out the ones that cannot migrate",
      :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(migration['branchOptions']).to eq(%w[main release])
      expect(nodes).to include(
        { 'variable' => { 'key' => 'DB_PASSWORD' }, 'defaultBranch' => '*' },
        { 'variable' => { 'key' => 'PROD_PASSWORD' }, 'defaultBranch' => 'main' }
      )
      expect(nodes.map { |node| node.dig('variable', 'key') }).not_to include('REVIEW_PASSWORD')
    end

    it 'leaves out variables that a secret was created from', :aggregate_failures do
      migrated = project.variables.find_by!(key: 'DB_PASSWORD')
      SecretsManagement::ProjectSecrets::CreateService.new(project, owner).execute(
        name: 'RENAMED', value: 'value', branch: '*', environment: '*', migrated_from_variable_id: migrated.id
      )

      post_graphql(query, current_user: current_user)

      expect(migration.dig('potentialSecrets', 'count')).to eq(2)
      expect(nodes.map { |node| node.dig('variable', 'key') }).to contain_exactly('API_PASSWORD', 'PROD_PASSWORD')
    end

    it 'avoids N+1 queries', :aggregate_failures do
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

      create(:ci_variable, :protected, project: project, key: 'STAGING_PASSWORD', masked: true,
        value: 'Staging2024Prod')
      create(:ci_variable, project: project, key: 'DB_PASSWORD', masked: true, value: 'Staging2024Prod',
        environment_scope: 'staging')

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
      expect(migration.dig('potentialSecrets', 'count')).to eq(5)
    end

    it 'reads no variable values' do
      expect(Ci::Variable).not_to receive(:attr_encrypted_decrypt)

      post_graphql(query, current_user: current_user)
    end

    it 'returns null for the field when OpenBao cannot be reached', :aggregate_failures do
      allow_next_instance_of(SecretsManagement::ProjectSecrets::ListService) do |service|
        allow(service).to receive(:execute)
          .and_raise(SecretsManagement::SecretsManagerClient::ConnectionError, 'connection refused')
      end

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(migration).to be_nil
    end

    it 'returns an error for the field when OpenBao denies listing the secrets', :aggregate_failures do
      allow_next_instance_of(SecretsManagement::ProjectSecrets::ListService) do |service|
        allow(service).to receive(:execute)
          .and_raise(SecretsManagement::SecretsManagerClient::ApiError, '1 error occurred: permission denied')
      end

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      )
      expect(migration).to be_nil
    end

    context 'when the query does not select the candidates' do
      let(:fields) { '__typename' }

      it 'does not list the secrets' do
        expect(SecretsManagement::ProjectSecrets::ListService).not_to receive(:new)

        post_graphql(query, current_user: current_user)

        expect(migration['__typename']).to eq('CiVariablesSecretsMigration')
      end
    end
  end

  context 'with a granular personal access token' do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_secrets_manager, :read_variable]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_secrets_manager do
      let(:parent_data_path) { %i[project_secrets_manager] }
      let(:field_data_path) { %i[project_secrets_manager ci_variables_secrets_migration] }
    end

    context 'when the token also allows reading variables' do
      let(:pat) do
        assignables = %i[read_secrets_manager read_variable].map do |permission|
          ::Authz::PermissionGroups::Assignable.for_permission(permission).min_by(&:name).name
        end

        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project), permissions: assignables.uniq)
      end

      it 'returns the field' do
        request

        expect(migration.dig('potentialSecrets', 'count')).to eq(2)
      end
    end
  end

  context 'with a Developer, who cannot manage CI/CD variables' do
    let(:current_user) { developer }

    it 'returns null for the field only', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_data_at(:project_secrets_manager)).to be_present
      expect(migration).to be_nil
    end
  end

  context 'when the secrets manager is not active' do
    it 'returns null for the field only', :aggregate_failures do
      inactive_project = create(:project, group: project.group)
      inactive_project.add_maintainer(maintainer)
      create(:project_secrets_manager, :provisioning, project: inactive_project)

      post_graphql(migration_query(inactive_project), current_user: maintainer)

      expect(graphql_data_at(:project_secrets_manager)).to be_present
      expect(graphql_data_at(:project_secrets_manager, :ci_variables_secrets_migration)).to be_nil
    end
  end

  context 'when the project is archived' do
    before do
      project.update!(archived: true)
    end

    it 'returns null for the field only', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_data_at(:project_secrets_manager)).to be_present
      expect(migration).to be_nil
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(secrets_manager_ci_variables_migration_phase1: false)
    end

    it 'returns null' do
      post_graphql(query, current_user: current_user)

      expect(migration).to be_nil
    end
  end
end
