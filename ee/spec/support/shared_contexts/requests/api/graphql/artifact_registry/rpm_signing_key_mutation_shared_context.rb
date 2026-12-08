# frozen_string_literal: true

using RSpec::Parameterized::TableSyntax

RSpec.shared_context 'with an Artifact Registry RPM signing key mutation' do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_organization) { organization }
  let_it_be(:current_user) { create(:organization_user, organization: organization).user }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:other_organization) { create(:organization) }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:keys_url) { "#{base_url}/api/v1/#{slug}/rpm/signing_keys" }
  let(:key_id) { '0190a8a8-0000-7000-8000-000000000001' }
  let(:key_url) { "#{keys_url}/#{key_id}" }

  let(:key_body) do
    {
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'rsa3072',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'public_key' => 'armored', 'default' => true,
      'origin' => 'generated', 'repositories_count' => 0, 'created_at' => '2026-11-30T10:00:00Z', 'created_by' => '1'
    }
  end

  include_context 'with a resolved Artifact Registry handle'

  before do
    organization.clear_memoization(:artifact_registry_client)
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return(token)
    end
  end

  def ar_error(code, message, request_id: 'req-1')
    { error: { code: code, message: message, request_id: request_id } }.to_json
  end
end

# Needs `ar_method` and `ar_url`. A Symbol in the `rpm_flag` column names the `let` that holds its actor.
RSpec.shared_examples 'an Artifact Registry RPM signing key mutation gate' do
  where(:case_name, :ui_flag, :rpm_flag, :user) do
    'the artifact_registry_ui flag is off'             | false | true                | :current_user
    'the artifact_registry_go_debian_rpm flag is off'  | true  | false               | :current_user
    'the rpm flag is on for another organization only' | true  | :other_organization | :current_user
    'the user is not a member of the organization'     | true  | true                | :non_member
    'the request is unauthenticated'                   | true  | true                | nil
  end

  with_them do
    it 'raises a top-level ResourceNotAvailable and sends nothing to AR', :aggregate_failures do
      stub_feature_flags(
        artifact_registry_ui: ui_flag,
        artifact_registry_go_debian_rpm: rpm_flag.is_a?(Symbol) ? public_send(rpm_flag) : rpm_flag
      )
      ar_request = stub_request(ar_method, ar_url)

      post_graphql_mutation(mutation, current_user: user && public_send(user))

      expect(graphql_errors).to include(a_hash_including('message' => /don't have permission/))
      expect(ar_request).not_to have_been_requested
    end
  end

  it 'reaches AR when the rpm flag is on for this organization only' do
    stub_feature_flags(artifact_registry_go_debian_rpm: organization)
    ar_request = stub_request(ar_method, ar_url)

    post_graphql_mutation(mutation, current_user: current_user)

    expect(ar_request).to have_been_requested
  end
end

# Needs `ar_method` and `ar_url`.
RSpec.shared_examples 'an Artifact Registry RPM signing key mutation outage' do
  it 'raises the top-level service unavailable error carrying the Retry-After hint', :aggregate_failures do
    stub_request(ar_method, ar_url).to_return(
      status: 503, headers: json_headers.merge('Retry-After' => '1'),
      body: ar_error('service_unavailable', 'every signing-key generation slot is in use', request_id: 'req-503')
    )

    post_graphql_mutation(mutation, current_user: current_user)

    expect(graphql_errors).to contain_exactly(a_hash_including(
      'message' => 'The Artifact Registry service is unavailable.',
      'extensions' => { 'request_id' => 'req-503', 'retry_after' => 1 }
    ))
  end

  it 'renders a top-level ResourceNotAvailable when AR refuses the caller' do
    stub_request(ar_method, ar_url)
      .to_return(status: 403, headers: json_headers, body: ar_error('forbidden', 'forbidden'))

    post_graphql_mutation(mutation, current_user: current_user)

    expect(graphql_errors).to include(a_hash_including('message' => /don't have permission/))
  end
end
