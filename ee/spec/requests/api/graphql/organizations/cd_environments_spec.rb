# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization cd_environments', feature_category: :continuous_delivery do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }
  let_it_be(:org_environment) { create(:cd_environment, :production, organization: organization) }
  let_it_be(:org_staging_environment) { create(:cd_environment, :staging, organization: organization) }
  let_it_be(:other_org_environment) { create(:cd_environment, organization: other_organization) }
  let_it_be(:organization_owner) { create(:organization_user, :owner, organization: organization).user }
  let_it_be(:organization_member) { create(:organization_user, organization: organization).user }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:owner_pat) { create(:personal_access_token, user: organization_owner) }

  let(:current_user) { organization_owner }
  let(:tier) { nil }
  let(:query) do
    <<~QUERY
      query organizationCdEnvironments($id: OrganizationsOrganizationID!, $tier: CdEnvironmentTier) {
        organization(id: $id) {
          id
          cdEnvironments(tier: $tier) {
            nodes {
              id
              name
              organization { id }
            }
          }
        }
      }
    QUERY
  end

  subject(:post_query) do
    post_graphql(query, current_user: current_user,
      variables: { id: organization.to_global_id.to_s, tier: tier })
  end

  context 'when the user is an organization owner' do
    it 'returns environments attached to the organization, exposing the parent organization', :aggregate_failures do
      post_query

      expect(environments_response).to contain_exactly(
        a_graphql_entity_for(org_environment, :name),
        a_graphql_entity_for(org_staging_environment, :name)
      )

      org_env_response = environments_response.find { |env| env['name'] == org_environment.name }

      expect(org_env_response).to include('organization' => a_graphql_entity_for(organization))
    end

    context 'when filtering by tier' do
      let(:tier) { 'PRODUCTION' }

      it 'returns only environments matching the tier' do
        post_query

        expect(environments_response).to contain_exactly(
          a_graphql_entity_for(org_environment, :name)
        )
      end
    end

    context 'when filtering by a tier with no matching environments' do
      let(:tier) { 'DEVELOPMENT' }

      it 'returns an empty list' do
        post_query

        expect(environments_response).to be_empty
      end
    end

    context 'with granular tokens' do
      let_it_be(:granular_organization) { create(:organization, owners: non_member) }
      let_it_be(:granular_environment) do
        create(:cd_environment, organization: granular_organization)
      end

      let_it_be(:user) { non_member }

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_cd_environment, :read_organization] do
        let(:boundary_object) { :instance }
        let(:query) do
          <<~QUERY
            query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
              organization(id: $id) {
                cdEnvironments { nodes { name } }
              }
            }
          QUERY
        end

        let(:request) do
          post_graphql(query, variables: { id: granular_organization.to_global_id.to_s },
            token: { personal_access_token: pat })
        end
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_cd_environment, :read_organization] do
        let_it_be(:granular_application) { create(:cd_application, organization: granular_organization) }
        let_it_be(:granular_service_health) do
          create(:cd_service_environment_health,
            service: create(:cd_service, application: granular_application), environment: granular_environment)
        end

        let(:boundary_object) { :instance }
        let(:query) do
          <<~QUERY
            query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
              organization(id: $id) {
                cdEnvironments { nodes { applications { nodes { servicesCount } } } }
              }
            }
          QUERY
        end

        let(:request) do
          post_graphql(query, variables: { id: granular_organization.to_global_id.to_s },
            token: { personal_access_token: pat })
        end
      end
    end
  end

  context 'with services reporting health for the production environment' do
    before_all do
      app_a = create(:cd_application, organization: organization)
      app_b = create(:cd_application, organization: organization)
      create(:cd_service_environment_health, service: create(:cd_service, application: app_a),
        environment: org_environment)
      create(:cd_service_environment_health, service: create(:cd_service, application: app_a),
        environment: org_environment)
      create(:cd_service_environment_health, service: create(:cd_service, application: app_b),
        environment: org_environment)
    end

    describe 'applicationsCount' do
      let(:applications_count_query) do
        <<~QUERY
          query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
            organization(id: $id) {
              cdEnvironments { nodes { name applicationsCount } }
            }
          }
        QUERY
      end

      let(:run_query) do
        -> do
          post_graphql(applications_count_query, current_user: current_user,
            variables: { id: organization.to_global_id.to_s })
        end
      end

      it 'returns the distinct application count for each environment' do
        run_query.call

        prod = environments_response.find { |env| env['name'] == org_environment.name }
        staging = environments_response.find { |env| env['name'] == org_staging_environment.name }

        expect(prod['applicationsCount']).to eq(2)
        expect(staging['applicationsCount']).to eq(0)
      end

      it 'does not run an extra query per environment (no N+1)' do
        run_query.call # warm caches

        control = ActiveRecord::QueryRecorder.new { run_query.call }

        extra_environment = create(:cd_environment, organization: organization)
        create(:cd_service_environment_health,
          service: create(:cd_service, application: create(:cd_application, organization: organization)),
          environment: extra_environment)

        expect { run_query.call }.not_to exceed_query_limit(control)
      end
    end

    describe 'servicesCount' do
      let(:services_count_query) do
        <<~QUERY
          query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
            organization(id: $id) {
              cdEnvironments { nodes { name servicesCount } }
            }
          }
        QUERY
      end

      let(:run_query) do
        -> do
          post_graphql(services_count_query, current_user: current_user,
            variables: { id: organization.to_global_id.to_s })
        end
      end

      it 'returns the service count for each environment' do
        run_query.call

        prod = environments_response.find { |env| env['name'] == org_environment.name }
        staging = environments_response.find { |env| env['name'] == org_staging_environment.name }

        expect(prod['servicesCount']).to eq(3)
        expect(staging['servicesCount']).to eq(0)
      end

      it 'does not run an extra query per environment (no N+1)' do
        run_query.call # warm caches

        control = ActiveRecord::QueryRecorder.new { run_query.call }

        extra_environment = create(:cd_environment, organization: organization)
        create(:cd_service_environment_health,
          service: create(:cd_service, application: create(:cd_application, organization: organization)),
          environment: extra_environment)

        expect { run_query.call }.not_to exceed_query_limit(control)
      end
    end
  end

  describe 'applications' do
    let(:applications_query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
          organization(id: $id) {
            cdEnvironments {
              nodes {
                name
                applications {
                  nodes {
                    servicesCount
                    application { name }
                    serviceEnvironmentHealths {
                      nodes { service { name } deployedVersions { nodes { name } } }
                    }
                  }
                }
              }
            }
          }
        }
      QUERY
    end

    let(:run_query) do
      -> do
        post_graphql(applications_query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s })
      end
    end

    let_it_be(:zebra_app) { create(:cd_application, organization: organization, name: 'zebra-app') }
    let_it_be(:alpha_app) { create(:cd_application, organization: organization, name: 'alpha-app') }
    let_it_be(:alpha_api) { create(:cd_service, application: alpha_app, name: 'api') }
    let_it_be(:alpha_worker) { create(:cd_service, application: alpha_app, name: 'worker') }
    let_it_be(:zebra_web) { create(:cd_service, application: zebra_app, name: 'web') }
    let_it_be(:api_version) do
      create(:cd_version, artifact_source: create(:cd_artifact_source, service: alpha_api), name: 'v4-2-0')
    end

    before_all do
      create(:cd_service_environment_health, service: alpha_api, environment: org_environment)
      create(:cd_service_environment_health, service: alpha_worker, environment: org_environment)
      create(:cd_service_environment_health, service: zebra_web, environment: org_environment)

      version_set = create(:cd_version_set, application: alpha_app)
      create(:cd_version_set_entry, version_set: version_set, version: api_version)
      rollout = create(:cd_rollout, version_set: version_set, application: alpha_app)
      rollout_environment = create(:cd_rollout_environment, rollout: rollout, environment: org_environment)
      create(:cd_deployment, service: alpha_api, rollout_environment: rollout_environment, started_at: Time.current)
    end

    it 'returns each application with its services and their deployed versions, ordered by name' do
      run_query.call

      prod = environments_response.find { |env| env['name'] == org_environment.name }

      expect(prod.dig('applications', 'nodes')).to eq([
        {
          'servicesCount' => 2,
          'application' => { 'name' => 'alpha-app' },
          'serviceEnvironmentHealths' => { 'nodes' => [
            { 'service' => { 'name' => 'api' }, 'deployedVersions' => { 'nodes' => [{ 'name' => 'v4-2-0' }] } },
            { 'service' => { 'name' => 'worker' }, 'deployedVersions' => { 'nodes' => [] } }
          ] }
        },
        {
          'servicesCount' => 1,
          'application' => { 'name' => 'zebra-app' },
          'serviceEnvironmentHealths' => { 'nodes' => [
            { 'service' => { 'name' => 'web' }, 'deployedVersions' => { 'nodes' => [] } }
          ] }
        }
      ])
    end

    it 'lists an application as soon as one of its services finishes deploying, before health is reported' do
      omega_app = create(:cd_application, organization: organization, name: 'omega-app')
      omega_web = create(:cd_service, application: omega_app, name: 'web')
      rollout = create(:cd_rollout, version_set: create(:cd_version_set, application: omega_app))
      rollout_environment = create(:cd_rollout_environment, rollout: rollout, environment: org_environment)
      create(:cd_deployment, service: omega_web, rollout_environment: rollout_environment, state: :deploying)
        .mark_healthy!

      run_query.call

      prod = environments_response.find { |env| env['name'] == org_environment.name }
      omega = prod.dig('applications', 'nodes').find { |node| node.dig('application', 'name') == 'omega-app' }

      expect(omega).to eq(
        'servicesCount' => 1,
        'application' => { 'name' => 'omega-app' },
        'serviceEnvironmentHealths' => { 'nodes' => [
          { 'service' => { 'name' => 'web' }, 'deployedVersions' => { 'nodes' => [] } }
        ] }
      )
    end

    it 'does not run extra queries per application, service, or deployed version (no N+1)' do
      run_query.call # warm caches

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      create(:cd_service_environment_health,
        service: create(:cd_service, application: create(:cd_application, organization: organization)),
        environment: org_environment)
      create(:cd_service_environment_health, service: create(:cd_service, application: alpha_app),
        environment: org_environment)

      expect { run_query.call }.not_to exceed_query_limit(control)
    end
  end

  describe 'latestFinishedRolloutEnvironment' do
    let(:latest_finished_query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
          organization(id: $id) {
            cdEnvironments { nodes { name latestFinishedRolloutEnvironment { id finishedAt } } }
          }
        }
      QUERY
    end

    let(:run_query) do
      -> do
        post_graphql(latest_finished_query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s })
      end
    end

    let_it_be(:rollouts_application) { create(:cd_application, organization: organization) }

    let_it_be(:latest_completed) do
      create_completed_rollout_environment(org_environment, finished_at: 1.day.ago)
    end

    before_all do
      create_completed_rollout_environment(org_environment, finished_at: 2.days.ago)
      create(:cd_rollout_environment, environment: org_environment, state: :in_progress,
        rollout: create(:cd_rollout, application: rollouts_application,
          version_set: create(:cd_version_set, application: rollouts_application)))
    end

    it 'returns the most recently completed rollout environment for each environment' do
      run_query.call

      prod = environments_response.find { |env| env['name'] == org_environment.name }
      staging = environments_response.find { |env| env['name'] == org_staging_environment.name }

      expect(prod['latestFinishedRolloutEnvironment']).to a_graphql_entity_for(latest_completed)
      expect(staging['latestFinishedRolloutEnvironment']).to be_nil
    end

    it 'does not run an extra query per environment (no N+1)' do
      run_query.call # warm caches

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      extra_environment = create(:cd_environment, organization: organization)
      create_completed_rollout_environment(extra_environment, finished_at: 3.days.ago)

      expect { run_query.call }.not_to exceed_query_limit(control)
    end

    def create_completed_rollout_environment(environment, finished_at:)
      rollout = create(:cd_rollout, application: rollouts_application, state: :completed,
        version_set: create(:cd_version_set, application: rollouts_application),
        workflow_ref: 'refs/workflows/1')

      create(:cd_rollout_environment, rollout: rollout, environment: environment, state: :completed)
        .tap { |record| record.update_column(:finished_at, finished_at) }
    end
  end

  describe 'search' do
    let_it_be(:payments_env) do
      create(:cd_environment, organization: organization, name: 'payments-prod', description: 'Payments production')
    end

    let(:search_query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!, $search: String) {
          organization(id: $id) {
            cdEnvironments(search: $search) { nodes { name } }
          }
        }
      QUERY
    end

    let(:run_query) do
      -> do
        post_graphql(search_query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s, search: 'payments' })
      end
    end

    it 'returns only environments matching the search term' do
      run_query.call

      expect(environments_response.pluck('name')).to contain_exactly(payments_env.name)
    end

    it 'does not run an extra query per environment (no N+1)' do
      run_query.call # warm caches

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      create(:cd_environment, organization: organization, name: 'payments-staging', description: 'Payments staging')

      expect { run_query.call }.not_to exceed_query_limit(control)
    end
  end

  describe 'applicationId' do
    let_it_be(:application) { create(:cd_application, organization: organization) }
    let_it_be(:other_application) { create(:cd_application, organization: organization) }
    let_it_be(:other_org_application) { create(:cd_application, organization: other_organization) }

    let(:application_gid) { application.to_global_id.to_s }
    let(:application_query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!, $applicationId: CdApplicationID,
          $tier: CdEnvironmentTier) {
          organization(id: $id) {
            cdEnvironments(applicationId: $applicationId, tier: $tier) { nodes { name } }
          }
        }
      QUERY
    end

    let(:run_query) do
      -> do
        post_graphql(application_query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s, applicationId: application_gid, tier: tier })
      end
    end

    before_all do
      # Two services of the same application in org_environment: the filtered
      # connection must still contain that environment only once.
      create(:cd_service_environment_health, service: create(:cd_service, application: application),
        environment: org_environment)
      create(:cd_service_environment_health, service: create(:cd_service, application: application),
        environment: org_environment)

      create(:cd_service_environment_health, service: create(:cd_service, application: other_application),
        environment: org_staging_environment)
      create(:cd_service_environment_health, service: create(:cd_service, application: other_org_application),
        environment: other_org_environment)
    end

    it 'returns each environment where the application has services deployed exactly once' do
      run_query.call

      expect(environments_response.pluck('name')).to contain_exactly(org_environment.name)
    end

    context 'when the application belongs to another organization' do
      let(:application_gid) { other_org_application.to_global_id.to_s }

      it 'returns an empty list without revealing whether the application exists' do
        run_query.call

        expect(environments_response).to be_empty
      end
    end

    context 'when the application does not exist' do
      let(:application_gid) do
        ::Gitlab::GlobalId.build(model_name: 'Cd::Application', id: non_existing_record_id).to_s
      end

      it 'returns an empty list' do
        run_query.call

        expect(environments_response).to be_empty
      end
    end

    context 'when combined with a tier filter matching the environment' do
      let(:tier) { 'PRODUCTION' }

      it 'returns the environment' do
        run_query.call

        expect(environments_response.pluck('name')).to contain_exactly(org_environment.name)
      end
    end

    context 'when combined with a tier filter excluding the environment' do
      let(:tier) { 'STAGING' }

      it 'returns an empty list' do
        run_query.call

        expect(environments_response).to be_empty
      end
    end

    it 'does not run an extra query per environment (no N+1)' do
      run_query.call # warm caches

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      extra_environment = create(:cd_environment, organization: organization)
      create(:cd_service_environment_health, service: create(:cd_service, application: application),
        environment: extra_environment)

      expect { run_query.call }.not_to exceed_query_limit(control)
    end
  end

  describe 'filtering by status' do
    let_it_be(:healthy_environment) { create(:cd_environment, organization: organization) }
    let_it_be(:degraded_environment) { create(:cd_environment, organization: organization) }
    let_it_be(:failed_environment) { create(:cd_environment, organization: organization) }
    let_it_be(:deploying_environment) { create(:cd_environment, organization: organization) }

    let(:query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!, $status: CdEnvironmentStatus) {
          organization(id: $id) {
            cdEnvironments(status: $status) { nodes { name } }
          }
        }
      QUERY
    end

    before_all do
      app = create(:cd_application, organization: organization)
      create(:cd_service_environment_health, service: create(:cd_service, application: app),
        environment: healthy_environment, health: :healthy)
      create(:cd_service_environment_health, service: create(:cd_service, application: app),
        environment: degraded_environment, health: :degraded)
      create(:cd_service_environment_health, service: create(:cd_service, application: app),
        environment: failed_environment, health: :failed)

      rollout = create(:cd_rollout, version_set: create(:cd_version_set, application: app))
      create(:cd_rollout_environment, rollout: rollout, environment: deploying_environment, state: :in_progress)
    end

    subject(:post_query) do
      post_graphql(query, current_user: current_user,
        variables: { id: organization.to_global_id.to_s, status: status })
    end

    def environment_names
      environments_response.pluck('name')
    end

    context 'with HEALTHY' do
      let(:status) { 'HEALTHY' }

      it 'returns only environments whose worst health is healthy' do
        post_query

        expect(environment_names).to contain_exactly(healthy_environment.name)
      end
    end

    context 'with DEGRADED' do
      let(:status) { 'DEGRADED' }

      it 'returns environments whose worst health is degraded or failed' do
        post_query

        expect(environment_names).to contain_exactly(degraded_environment.name, failed_environment.name)
      end
    end

    context 'with DEPLOYING' do
      let(:status) { 'DEPLOYING' }

      it 'returns only environments with a rollout environment in progress' do
        post_query

        expect(environment_names).to contain_exactly(deploying_environment.name)
      end
    end

    it 'does not add queries per matching environment (no N+1)' do
      run_query = -> do
        post_graphql(query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s, status: 'DEGRADED' })
      end

      run_query.call

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      extra_environment = create(:cd_environment, organization: organization)
      create(:cd_service_environment_health,
        service: create(:cd_service, application: create(:cd_application, organization: organization)),
        environment: extra_environment, health: :degraded)

      expect { run_query.call }.not_to exceed_query_limit(control)
    end
  end

  describe 'healthStatus' do
    let(:health_status_query) do
      <<~QUERY
        query organizationCdEnvironments($id: OrganizationsOrganizationID!) {
          organization(id: $id) {
            cdEnvironments { nodes { name healthStatus } }
          }
        }
      QUERY
    end

    let(:run_query) do
      -> do
        post_graphql(health_status_query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s })
      end
    end

    before_all do
      app = create(:cd_application, organization: organization)
      create(:cd_service_environment_health, service: create(:cd_service, application: app),
        environment: org_environment, health: :healthy)
      create(:cd_service_environment_health, service: create(:cd_service, application: app),
        environment: org_environment, health: :degraded)
    end

    it 'returns the worst observed health, or null when no health is reported', :aggregate_failures do
      run_query.call

      prod = environments_response.find { |env| env['name'] == org_environment.name }
      staging = environments_response.find { |env| env['name'] == org_staging_environment.name }

      expect(prod['healthStatus']).to eq('DEGRADED')
      expect(staging['healthStatus']).to be_nil
    end

    it 'does not run an extra query per environment (no N+1)' do
      run_query.call # warm caches

      control = ActiveRecord::QueryRecorder.new { run_query.call }

      extra_environment = create(:cd_environment, organization: organization)
      create(:cd_service_environment_health,
        service: create(:cd_service, application: create(:cd_application, organization: organization)),
        environment: extra_environment, health: :failed)

      expect { run_query.call }.not_to exceed_query_limit(control)
    end
  end

  context 'when the user is a non-owner organization member' do
    let(:current_user) { organization_member }

    it 'does not return the environments' do
      post_query

      expect(environments_response).to be_nil
    end
  end

  context 'when the user is not a member of the organization' do
    let(:current_user) { non_member }

    it 'does not return the environments' do
      post_query

      expect(environments_response).to be_nil
    end
  end

  context 'when the ai_native_deploy feature flag is disabled' do
    before do
      stub_feature_flags(ai_native_deploy: false)
    end

    it 'does not return the environments' do
      post_query

      expect(environments_response).to be_nil
    end
  end

  def api(path, user = nil, **options)
    options[:personal_access_token] = owner_pat if user == organization_owner && !options.key?(:personal_access_token)

    super
  end

  def environments_response
    graphql_dig_at(graphql_data, :organization, :cd_environments, :nodes)
  end
end
