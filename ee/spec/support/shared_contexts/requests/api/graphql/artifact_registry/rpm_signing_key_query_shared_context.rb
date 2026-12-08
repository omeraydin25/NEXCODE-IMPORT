# frozen_string_literal: true

# Needs `field_selection`, the RPM signing key field with its arguments and subselection.
RSpec.shared_context 'with an Artifact Registry RPM signing key query' do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:slug) { 'acme' }
  let(:keys_url) { "#{base_url}/api/v1/#{slug}/rpm/signing_keys" }
  let(:key_id) { '0190a8a8-0000-7000-8000-000000000001' }
  let(:key_body) do
    {
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'rsa4096',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'public_key' => 'armored', 'default' => true,
      'origin' => 'generated', 'repositories_count' => 3, 'created_at' => '2026-11-30T10:00:00Z', 'created_by' => '1'
    }
  end

  let(:query) do
    graphql_query_for(
      :organization,
      { id: organization.to_global_id.to_s },
      query_graphql_field(:artifact_registry, {}, "status #{field_selection}")
    )
  end

  let(:registry_data) { graphql_data.dig('organization', 'artifactRegistry') }

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for) { |user, _org| "token-for-#{user.id}" }
    end
  end

  # @note Unscoped by credential, so a read sent as any user, or as none, is caught.
  def stub_any_signing_key_read
    stub_request(:get, %r{\A#{Regexp.escape(keys_url)}})
  end
end

# Use with 'with an Artifact Registry RPM signing key query'. Needs `field_data`, the field's response data, and
# `stub_signing_key_read(status:, headers:, body:)`, which stubs the read as the current user and returns the stub.
RSpec.shared_examples 'an Artifact Registry RPM signing key query gate' do
  context 'when the query selects the field twice under aliases' do
    let(:query) do
      graphql_query_for(
        :organization,
        { id: organization.to_global_id.to_s },
        query_graphql_field(:artifact_registry, {}, "#{field_selection} second: #{field_selection}")
      )
    end

    it 'raises the call-count limit rather than issuing a second read', :aggregate_failures do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(/can be requested only for 1/)
      expect(read).to have_been_requested.once
    end
  end

  context 'when AR is unavailable' do
    it 'returns the service unavailable error with the request id and the Retry-After hint', :aggregate_failures do
      stub_signing_key_read(status: 503, headers: { 'Retry-After' => '7' },
        body: { error: { code: 'service_unavailable', message: 'busy', request_id: 'req-9' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(field_data).to be_nil
      expect(graphql_errors).to contain_exactly(a_hash_including(
        'message' => 'The Artifact Registry service is unavailable.',
        'extensions' => { 'request_id' => 'req-9', 'retry_after' => 7 }
      ))
    end
  end

  context 'when AR answers 404 for the namespace read' do
    before do
      stub_request(:get, namespace_url).to_return(status: 404, headers: json_headers, body: {}.to_json)
    end

    it 'resolves the field null without a read or an error', :aggregate_failures do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).not_to have_been_requested
      expect(field_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is off' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: false)
    end

    it 'resolves the field null without a read, while the registry still renders', :aggregate_failures do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).not_to have_been_requested
      expect(registry_data['status']).to eq('active')
      expect(field_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is on for another organization only' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: create(:organization))
    end

    it 'resolves the field null without a read', :aggregate_failures do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(read).not_to have_been_requested
      expect(field_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is on for this organization only' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: organization)
    end

    it 'issues the read' do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested.once
    end
  end

  context 'when the artifact_registry_ui flag is off' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'resolves the registry null without a read', :aggregate_failures do
      read = stub_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end

  context 'when the request is unauthenticated' do
    it 'resolves the registry null without a read', :aggregate_failures do
      read = stub_any_signing_key_read

      post_graphql(query, current_user: nil)

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end

  context 'when the user is not a member of the organization' do
    it 'resolves the registry null without a read', :aggregate_failures do
      read = stub_any_signing_key_read

      post_graphql(query, current_user: create(:user))

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end
end
