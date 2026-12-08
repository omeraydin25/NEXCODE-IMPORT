# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry Integration (GraphQL fixtures)', type: :request,
  feature_category: :artifact_registry do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  base_output_path = 'graphql/packages_and_registries/artifact_registry/integration'

  let_it_be_with_refind(:organization) { create(:organization) }
  let_it_be(:user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{name}" }
  let(:artifact_url) { "#{repository_url}/#{format}/#{family}/#{artifact_id}" }
  let(:artifact_id) { '01937b2e-0000-7000-8000-000000000001' }

  let(:repository_body) do
    {
      'id' => '01937b2e-0000-7000-8000-000000000010',
      'name' => name,
      'format' => format,
      'kind' => 'hosted',
      'visibility' => 'private',
      'artifacts_count' => 3,
      'downloads_count' => 340,
      'size_bytes' => 2048,
      'created_at' => '2026-05-12T09:24:00Z',
      'last_updated_at' => '2026-07-02T11:30:00Z',
      'settings' => {},
      'permissions' => ArtifactRegistry::Permissions::Verdicts::REPOSITORY_ACTIONS.index_with(true)
    }
  end

  let(:variables) do
    { organizationId: organization.to_global_id.to_s, name: name, artifactId: artifact_id }
  end

  include_context 'with a resolved Artifact Registry handle'
  include_context 'with Artifact Registry fixture setup'

  before do
    stub_request(:get, repository_url)
      .with(query: hash_including({}))
      .to_return(status: 200, headers: json_headers, body: repository_body.to_json)
  end

  def record(query_file, extra_variables = {})
    query_path = "packages_and_registries/artifact_registry/graphql/queries/#{query_file}"

    post_graphql(get_graphql_query_as_string(query_path, ee: true),
      current_user: user, variables: variables.merge(extra_variables))

    expect_graphql_errors_to_be_empty
  end

  context 'with a Maven package' do
    let(:name) { 'maven-repository' }
    let(:format) { 'maven' }
    let(:family) { 'packages' }

    before do
      stub_request(:get, artifact_url).to_return(status: 200, headers: json_headers,
        body: { 'id' => artifact_id, 'group_id' => 'com.example.payments', 'artifact_id' => 'payment-core' }.to_json)

      stub_request(:get, "#{artifact_url}/versions").with(query: hash_including({}))
        .to_return(status: 200, headers: json_headers, body: [
          { 'id' => '01937b2e-0000-7000-8000-000000000101', 'version' => '3.2.1',
            'created_at' => '2026-06-10T00:00:00Z' },
          { 'id' => '01937b2e-0000-7000-8000-000000000102', 'version' => '2.0.0',
            'created_at' => '2026-04-02T00:00:00Z' }
        ].to_json)
    end

    it "#{base_output_path}/artifact_maven.query.graphql.json" do
      record('get_artifact.query.graphql')

      expect(graphql_data_at(:organization, :artifact_registry_repository, :package, :group_id))
        .to eq('com.example.payments')
    end

    it "#{base_output_path}/artifact_versions_maven.query.graphql.json" do
      record('get_artifact_versions.query.graphql', sort: 'CREATED_AT_DESC', first: 20)

      expect(graphql_data_at(:organization, :artifact_registry_repository, :package, :versions, :nodes).size).to eq(2)
    end
  end

  context 'with a container image' do
    let(:name) { 'container-images' }
    let(:format) { 'docker' }
    let(:family) { 'images' }

    before do
      stub_request(:get, artifact_url).to_return(status: 200, headers: json_headers,
        body: { 'id' => artifact_id, 'name' => 'payment-service' }.to_json)

      stub_request(:get, "#{artifact_url}/manifests").with(query: hash_including({}))
        .to_return(status: 200, headers: json_headers, body: [
          { 'id' => '01937b2e-0000-7000-8000-000000000201',
            'digest' => 'sha256:3f2a9c1e7b4d8a6f0c5e2b9d1a7f4c8e6b3d0a9f2c5e8b1d4a7f0c3e6b9d2a5f',
            'media_type' => 'application/vnd.oci.image.index.v1+json', 'size' => 2097152,
            'created_at' => '2026-06-10T00:00:00Z' },
          { 'id' => '01937b2e-0000-7000-8000-000000000202',
            'digest' => 'sha256:9e1d4b7a2c5f8e0b3d6a9c2f5e8b1d4a7c0f3e6b9d2a5c8f1e4b7d0a3c6f9e2b',
            'media_type' => 'application/vnd.oci.image.manifest.v1+json', 'size' => 1048576,
            'created_at' => '2026-04-02T00:00:00Z' }
        ].to_json)
    end

    it "#{base_output_path}/artifact_image.query.graphql.json" do
      record('get_artifact.query.graphql')

      expect(graphql_data_at(:organization, :artifact_registry_repository, :image, :name)).to eq('payment-service')
    end

    it "#{base_output_path}/artifact_manifests_image.query.graphql.json" do
      record('get_artifact_manifests.query.graphql', sort: 'CREATED_AT_DESC', includeReferrers: true, first: 20)

      expect(graphql_data_at(:organization, :artifact_registry_repository, :image, :manifests, :nodes).size).to eq(2)
    end
  end

  context 'with a package Artifact Registry does not hold' do
    let(:name) { 'maven-releases' }
    let(:format) { 'maven' }
    let(:family) { 'packages' }

    before do
      stub_request(:get, artifact_url).to_return(status: 404, headers: json_headers, body: '{}')
    end

    it "#{base_output_path}/artifact_not_found.query.graphql.json" do
      record('get_artifact.query.graphql')

      expect(graphql_data_at(:organization, :artifact_registry_repository, :package)).to be_nil
    end
  end

  context 'with the repositories list and its RPM signing keys' do
    let(:name) { 'rpm-repository' }
    let(:format) { 'rpm' }
    let(:current_organization) { organization }
    let(:list_variables) { { organizationId: organization.to_global_id.to_s } }
    let(:keys_url) { "#{base_url}/api/v1/#{slug}/rpm/signing_keys" }
    let(:namespace_permissions) { ArtifactRegistry::Permissions::Verdicts::NAMESPACE_ACTIONS.index_with(true) }

    let(:default_key_body) do
      { 'id' => '0190a8a8-0000-7000-8000-000000000001', 'name' => 'release-key', 'algorithm' => 'rsa4096',
        'fingerprint' => '0123456789ABCDEF0123456789ABCDEF01234567', 'public_key' => 'armored', 'default' => true,
        'origin' => 'generated', 'repositories_count' => 1, 'created_at' => '2026-11-30T10:00:00Z',
        'created_by' => '1' }
    end

    let(:new_key_body) do
      default_key_body.merge('id' => '0190a8a8-0000-7000-8000-000000000002', 'name' => 'new-key',
        'algorithm' => 'rsa3072', 'fingerprint' => 'FEDCBA9876543210FEDCBA9876543210FEDCBA98', 'default' => false,
        'repositories_count' => 0)
    end

    def record_list(file, extra_variables = {})
      path = "packages_and_registries/artifact_registry/graphql/queries/#{file}"

      post_graphql(get_graphql_query_as_string(path, ee: true),
        current_user: user, variables: list_variables.merge(extra_variables))

      expect_graphql_errors_to_be_empty
    end

    def stub_keys(keys)
      stub_request(:get, keys_url).with(query: hash_including({}))
        .to_return(status: 200, headers: json_headers, body: { signing_keys: keys }.to_json)
    end

    it "#{base_output_path}/get_artifact_registry_repositories.query.graphql.json" do
      stub_request(:get, "#{base_url}/api/v1/#{slug}/repositories").with(query: hash_including({}))
        .to_return(status: 200, headers: json_headers,
          body: { 'repositories' => [repository_body],
                  'permissions' => namespace_permissions }.to_json)

      record_list('get_repositories.query.graphql', sort: 'LAST_UPDATED_AT_DESC', first: 20)

      expect(graphql_data_at(:organization, :artifact_registry_repositories, :nodes, :name)).to eq([name])
    end

    it "#{base_output_path}/get_artifact_registry_namespace_statistics.query.graphql.json" do
      stub_request(:get, "#{base_url}/api/v1/#{slug}/statistics")
        .to_return(status: 200, headers: json_headers,
          body: { 'repositories_count' => 1, 'deduplicated_size_bytes' => 2048 }.to_json)

      record_list('get_namespace_statistics.query.graphql')

      expect(graphql_data_at(:organization, :artifact_registry, :statistics, :repositories_count)).to eq('1')
    end

    it "#{base_output_path}/get_artifact_registry_permissions.query.graphql.json" do
      stub_request(:get, "#{base_url}/api/v1/#{slug}/namespace").with(query: { include_permissions: 'true' })
        .to_return(status: 200, headers: json_headers,
          body: { 'slug' => slug, 'created_at' => '2026-07-01T10:00:00Z',
                  'permissions' => namespace_permissions }.to_json)

      record_list('get_registry_permissions.query.graphql')

      expect(graphql_data_at(:organization, :artifact_registry, :user_permissions, :create_repository)).to be(true)
    end

    it "#{base_output_path}/get_artifact_registry_rpm_signing_keys.query.graphql.json" do
      stub_keys([default_key_body])

      record_list('get_rpm_signing_keys.query.graphql', first: 10)

      expect(graphql_data_at(:organization, :artifact_registry, :rpm_signing_keys, :nodes, :name))
        .to eq(['release-key'])
    end

    it "#{base_output_path}/rpm_signing_keys_after_create.query.graphql.json" do
      stub_keys([default_key_body, new_key_body])

      record_list('get_rpm_signing_keys.query.graphql', first: 10)

      expect(graphql_data_at(:organization, :artifact_registry, :rpm_signing_keys, :nodes, :name))
        .to eq(%w[release-key new-key])
    end

    # The mutation reads the organization from the request, not from its arguments.
    it "#{base_output_path}/create_artifact_registry_rpm_signing_key.mutation.graphql.json",
      :with_current_organization do
      stub_request(:post, keys_url).with(body: { name: 'new-key', algorithm: 'rsa3072' }.to_json)
        .to_return(status: 201, headers: json_headers, body: new_key_body.to_json)

      post_graphql(
        get_graphql_query_as_string(
          'packages_and_registries/artifact_registry/graphql/mutations/create_rpm_signing_key.mutation.graphql',
          ee: true),
        current_user: user, variables: { input: { name: 'new-key', algorithm: 'RSA3072' } })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:create_signing_key, :signing_key, :name)).to eq('new-key')
    end
  end
end
