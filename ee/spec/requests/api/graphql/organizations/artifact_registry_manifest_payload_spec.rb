# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry manifest payload field', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }
  let_it_be(:non_member) { create(:user) }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:current_user) { organization_user }

  let(:format) { 'docker' }
  let(:media_type) { 'application/vnd.docker.distribution.manifest.v2+json' }
  let(:repository_name) { 'container-images' }
  let(:image_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:digest) { "sha256:#{'a' * 64}" }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:manifest_url) { "#{repository_url}/#{format}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}" }
  let(:raw_url) { "#{manifest_url}/raw" }

  let(:repository_body) do
    {
      'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
      'name' => repository_name,
      'format' => format,
      'kind' => 'hosted',
      'visibility' => 'private',
      'settings' => {}
    }
  end

  let(:manifest_body) do
    { 'id' => 'm1000-0000-0000-0000-000000000000', 'digest' => digest, 'media_type' => media_type }
  end

  # Pretty-printed with a trailing newline, markup and non-ASCII UTF-8, so a value that was parsed,
  # trimmed, escaped or transcoded on the way no longer matches it.
  let(:payload) do
    <<~JSON
      {
         "schemaVersion": 2,
         "mediaType": "#{media_type}",
         "annotations": { "org.opencontainers.image.title": "<démo> & デモ" }
      }
    JSON
  end

  # The Manifest tab's operation: the repository, the manifest, and the payload, with nothing else.
  let(:query) do
    <<~QUERY
      query getArtifactRegistryManifestPayload(
        $id: OrganizationsOrganizationID!, $name: String!, $artifactId: ID!, $digest: String!
      ) {
        organization(id: $id) {
          id
          artifactRegistryRepository(name: $name) {
            id
            manifest(artifactId: $artifactId, digest: $digest) { id digest payload }
          }
        }
      }
    QUERY
  end

  let(:variables) do
    { id: organization.to_global_id.to_s, name: repository_name, artifactId: image_id, digest: digest }
  end

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return(token)
    end
  end

  subject(:post_query) { post_graphql(query, current_user: current_user, variables: variables) }

  def stub_repository_read(status: 200, body: repository_body.to_json, headers: json_headers)
    stub_request(:get, repository_url).to_return(status: status, body: body, headers: headers)
  end

  def stub_manifest_read(status: 200, body: manifest_body.to_json, headers: json_headers)
    stub_request(:get, manifest_url).to_return(status: status, body: body, headers: headers)
  end

  # Stubbed binary under the stored media type, as AR serves it and Net::HTTP reads it.
  def stub_raw_read(status: 200, body: payload.b, headers: { 'Content-Type' => media_type })
    stub_request(:get, raw_url).to_return(status: status, body: body, headers: headers)
  end

  def stub_reads
    [stub_repository_read, stub_manifest_read, stub_raw_read]
  end

  def error_envelope(code:, message: 'something went wrong', request_id: 'req-envelope-id')
    { error: { code: code, message: message, request_id: request_id } }
  end

  def manifest_response
    graphql_dig_at(graphql_data, :organization, :artifact_registry_repository, :manifest)
  end

  def payload_response
    manifest_response&.dig('payload')
  end

  def artifact_registry_requests
    a_request(:any, %r{\A#{Regexp.escape(base_url)}/})
  end

  # The user-facing reads an operation issues, leaving out the handle resolution, a cached service read.
  def user_facing_requests
    a_request(:any, %r{\A#{Regexp.escape(base_url)}/api/v1/})
  end

  shared_examples 'returning the stored payload for the format' do
    it 'returns the payload byte-identical, non-ASCII UTF-8 and markup included', :aggregate_failures do
      stub_reads

      post_query

      expect(payload_response).to eq(payload)
      expect(payload_response.bytes).to eq(payload.bytes)
      expect(graphql_errors).to be_nil
    end
  end

  context 'when the repository holds Docker images' do
    it_behaves_like 'returning the stored payload for the format'
  end

  context 'when the repository holds OCI images' do
    let(:format) { 'oci' }
    let(:media_type) { 'application/vnd.oci.image.index.v1+json' }
    let(:repository_name) { 'oci-artifacts' }

    it_behaves_like 'returning the stored payload for the format'
  end

  describe 'Artifact Registry requests' do
    it 'issues three requests for the Manifest tab operation, one of them the raw read', :aggregate_failures do
      repository, manifest, raw = stub_reads

      post_query

      expect(repository).to have_been_requested.once
      expect(manifest).to have_been_requested.once
      expect(raw).to have_been_requested.once
      expect(user_facing_requests).to have_been_made.times(3)
    end

    context 'when the operation selects the manifest without payload' do
      let(:query) do
        <<~QUERY
          query getArtifactRegistryManifest(
            $id: OrganizationsOrganizationID!, $name: String!, $artifactId: ID!, $digest: String!
          ) {
            organization(id: $id) {
              artifactRegistryRepository(name: $name) {
                manifest(artifactId: $artifactId, digest: $digest) { id digest mediaType }
              }
            }
          }
        QUERY
      end

      it 'issues no raw read', :aggregate_failures do
        _repository, _manifest, raw = stub_reads

        post_query

        expect(manifest_response['digest']).to eq(digest)
        expect(raw).not_to have_been_requested
      end
    end
  end

  context 'when the payload is not valid UTF-8' do
    let(:secret_bytes) { 'do-not-log-me' }
    let(:invalid_payload) { %({"note":"#{secret_bytes}\xFF\xFE"}\n).b }
    let(:logger) { instance_double(ArtifactRegistry::Logger) }
    let(:lines) { [] }

    before do
      allow(ArtifactRegistry::Logger).to receive(:build).and_return(logger)
      allow(logger).to receive(:warn) { |line| lines << line }
    end

    it 'resolves the payload null, logs the digest without the bytes, and still serializes the response',
      :aggregate_failures do
      stub_repository_read
      stub_manifest_read
      stub_raw_read(body: invalid_payload)

      post_query

      expect(response).to have_gitlab_http_status(:ok)
      expect(manifest_response['digest']).to eq(digest)
      expect(payload_response).to be_nil
      expect(graphql_errors).to be_nil
      expect(lines).to contain_exactly(a_hash_including(digest: digest, image_id: image_id))
      expect(lines.first.values.join(' ')).not_to include(secret_bytes)
      expect(response.body).not_to include(secret_bytes)
    end
  end

  # 404 resolves nil in the client; 401 and 403 raise AuthorizationError and take the query path's
  # existence-hiding arm. All three render cannot-display in the view.
  context 'when the raw read is rejected with a silent status' do
    where(:status) { [404, 401, 403] }

    with_them do
      it 'resolves the payload null with no error, the manifest still rendering', :aggregate_failures do
        stub_repository_read
        stub_manifest_read
        stub_raw_read(status: status, body: error_envelope(code: 'denied').to_json, headers: json_headers)

        post_query

        expect(payload_response).to be_nil
        expect(manifest_response['digest']).to eq(digest)
        expect(graphql_errors).to be_nil
      end
    end
  end

  context 'when the raw read maps to a service-unavailable error' do
    where(:status, :error_code, :request_id) do
      500 | 'internal'     | 'req-500'
      503 | 'unavailable'  | 'req-503'
      429 | 'rate_limited' | 'req-429'
    end

    with_them do
      it 'resolves the payload null beside the service-unavailable error, request_id preserved',
        :aggregate_failures do
        stub_repository_read
        stub_manifest_read
        stub_raw_read(status: status, body: error_envelope(code: error_code, request_id: request_id).to_json,
          headers: json_headers)

        post_query

        expect(payload_response).to be_nil
        expect(manifest_response['digest']).to eq(digest)
        expect_graphql_errors_to_include('The Artifact Registry service is unavailable.')
        expect(graphql_errors.first.dig('extensions', 'request_id')).to eq(request_id)
      end
    end
  end

  context 'when the raw read returns another client error' do
    it 'resolves the payload null beside a top-level error carrying the request_id', :aggregate_failures do
      stub_repository_read
      stub_manifest_read
      stub_raw_read(status: 422, body: error_envelope(code: 'unprocessable', request_id: 'req-422').to_json,
        headers: json_headers)

      post_query

      expect(payload_response).to be_nil
      expect(manifest_response['digest']).to eq(digest)
      expect(graphql_errors.first['extensions']).to eq('code' => 'unprocessable', 'request_id' => 'req-422')
    end
  end

  context 'when the raw read fails in transport' do
    it 'resolves the payload null beside the service-unavailable error', :aggregate_failures do
      stub_repository_read
      stub_manifest_read
      stub_request(:get, raw_url).to_raise(Faraday::ConnectionFailed)

      post_query

      expect(payload_response).to be_nil
      expect(manifest_response['digest']).to eq(digest)
      expect_graphql_errors_to_include('The Artifact Registry service is unavailable.')
    end
  end

  describe 'the one-payload-per-request budget' do
    let(:limit_error) { /"payload" field can be requested only once per HTTP request/ }

    context 'when payload is aliased in the same operation' do
      let(:query) do
        <<~QUERY
          query getArtifactRegistryManifestPayloadAliased(
            $id: OrganizationsOrganizationID!, $name: String!, $artifactId: ID!, $digest: String!
          ) {
            organization(id: $id) {
              artifactRegistryRepository(name: $name) {
                manifest(artifactId: $artifactId, digest: $digest) { payload second: payload }
              }
            }
          }
        QUERY
      end

      it 'raises the call-count limit without a second raw read', :aggregate_failures do
        *, raw = stub_reads

        post_query

        expect(payload_response).to eq(payload)
        expect(manifest_response['second']).to be_nil
        expect_graphql_errors_to_include(limit_error)
        expect(raw).to have_been_requested.once
      end
    end

    context 'when a multiplex carries payload in two operations' do
      def operation(name)
        <<~QUERY
          query #{name} {
            organization(id: "#{organization.to_global_id}") {
              artifactRegistryRepository(name: "#{repository_name}") {
                manifest(artifactId: "#{image_id}", digest: "#{digest}") { payload }
              }
            }
          }
        QUERY
      end

      def multiplex_errors
        json_response.pluck('errors').flatten.compact.pluck('message')
      end

      # Each operation has its own fingerprint, so FieldCallCount would give each a fresh budget.
      it 'raises the call-count limit in the second operation without a second raw read when the texts differ',
        :aggregate_failures do
        *, raw = stub_reads

        post_multiplex([{ query: operation('firstOperation') }, { query: operation('secondOperation') }],
          current_user: current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.first.dig('data', 'organization', 'artifactRegistryRepository', 'manifest', 'payload'))
          .to eq(payload)
        expect(multiplex_errors).to contain_exactly(limit_error)
        expect(raw).to have_been_requested.once
      end

      # Identical texts share a fingerprint, so a field's call-count limit trips in the second operation.
      it 'raises the call-count limit without a second raw read when the texts are identical', :aggregate_failures do
        *, raw = stub_reads

        post_multiplex([{ query: operation('sameOperation') }, { query: operation('sameOperation') }],
          current_user: current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(multiplex_errors).to contain_exactly(/field can be requested only/)
        expect(raw).to have_been_requested.once
      end
    end
  end

  shared_examples 'hiding the repository without reaching Artifact Registry' do
    it 'renders a null repository and no error, and builds no client', :aggregate_failures do
      expect(ArtifactRegistry::Client).not_to receive(:new)

      post_query

      expect(graphql_dig_at(graphql_data, :organization, :artifact_registry_repository)).to be_nil
      expect(artifact_registry_requests).not_to have_been_made
      expect(graphql_errors).to be_nil
    end
  end

  context 'when the artifact_registry_ui feature flag is disabled' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it_behaves_like 'hiding the repository without reaching Artifact Registry'
  end

  context 'when the user is not a member of the organization' do
    let(:current_user) { non_member }

    it_behaves_like 'hiding the repository without reaching Artifact Registry'
  end

  context 'when the caller is anonymous' do
    let(:current_user) { nil }

    it_behaves_like 'hiding the repository without reaching Artifact Registry'
  end

  describe 'granular PAT authorization' do
    before do
      stub_reads
    end

    # The payload authorizes through the organization-rooted repository read, like the rest of the
    # manifest subtree, so a token that reads the organization reads it too.
    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_organization do
      let(:user) { current_user }
      let(:boundary_object) { :instance }
      let(:request) do
        post_graphql(query, current_user: user, token: { personal_access_token: pat }, variables: variables)
      end

      let(:skipped_data_path) { %i[organization artifact_registry_repository manifest payload] }
    end
  end
end
