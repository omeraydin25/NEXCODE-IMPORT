# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry matching manifests count', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }

  let(:format) { 'docker' }
  let(:repository_name) { 'container-images' }
  let(:image_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:image_url) { "#{repository_url}/#{format}/images/#{image_id}" }
  let(:count_url) { "#{image_url}/manifests/count" }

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

  let(:image_body) { { 'id' => image_id, 'name' => 'api-gateway' } }

  let(:query) do
    <<~QUERY
      query(
        $id: OrganizationsOrganizationID!, $name: String!, $imageId: ID!,
        $createdAfter: Time, $createdBefore: Time, $includeReferrers: Boolean
      ) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            image(id: $imageId) {
              id
              matchingManifestsCount(
                createdAfter: $createdAfter, createdBefore: $createdBefore, includeReferrers: $includeReferrers
              ) {
                count
                hasMore
              }
            }
          }
        }
      }
    QUERY
  end

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return(token)
    end
  end

  def post_count_query(**arguments)
    post_graphql(query, current_user: organization_user,
      variables: { id: organization.to_global_id.to_s, name: repository_name, imageId: image_id, **arguments })
  end

  def stub_repository_and_image_reads
    stub_request(:get, repository_url).to_return(status: 200, body: repository_body.to_json, headers: json_headers)
    stub_request(:get, image_url).to_return(status: 200, body: image_body.to_json, headers: json_headers)
  end

  def stub_count_read(status: 200, body: { count: 42, has_more: false }.to_json, query: { include_referrers: 'false' })
    stub_request(:get, count_url).with(query: query).to_return(status: status, body: body, headers: json_headers)
  end

  def error_envelope(code:, request_id: 'req-envelope-id')
    { error: { code: code, message: 'something went wrong', request_id: request_id } }
  end

  def image_response
    graphql_dig_at(graphql_data, :organization, :artifact_registry_repository, :image)
  end

  def expect_null_count_beside_the_image
    expect(image_response['id']).to eq(image_id)
    expect(image_response.fetch('matchingManifestsCount')).to be_nil
    expect(graphql_errors).to be_nil
  end

  context 'when Artifact Registry answers the count' do
    where(:count, :has_more) do
      42   | false
      1000 | true
    end

    with_them do
      it 'renders count and hasMore from one count read that sends only include_referrers=false',
        :aggregate_failures do
        stub_repository_and_image_reads
        count_read = stub_count_read(body: { count: count, has_more: has_more }.to_json)

        post_count_query

        expect(image_response['matchingManifestsCount']).to eq('count' => count, 'hasMore' => has_more)
        expect(count_read).to have_been_requested.once
        expect(graphql_errors).to be_nil
      end
    end
  end

  context 'when Artifact Registry refuses the count read' do
    where(:status, :code) do
      401 | 'unauthorized'
      403 | 'forbidden'
      403 | 'namespace_suspended'
      404 | 'not_found'
      400 | 'bad_request'
      500 | 'internal_error'
      503 | 'service_unavailable'
    end

    with_them do
      it 'resolves the count null with no error, and the image still renders', :aggregate_failures do
        stub_repository_and_image_reads
        stub_count_read(status: status, body: error_envelope(code: code).to_json)

        post_count_query

        expect_null_count_beside_the_image
      end
    end
  end

  context 'when the count read times out' do
    it 'resolves the count null with no error, and the image still renders', :aggregate_failures do
      stub_repository_and_image_reads
      stub_request(:get, count_url).with(query: hash_including({})).to_timeout

      post_count_query

      expect_null_count_beside_the_image
    end
  end

  context 'when the count read cannot connect' do
    it 'resolves the count null with no error, and the image still renders', :aggregate_failures do
      stub_repository_and_image_reads
      stub_request(:get, count_url).with(query: hash_including({})).to_raise(Faraday::ConnectionFailed)

      post_count_query

      expect_null_count_beside_the_image
    end
  end

  context 'with filter arguments' do
    it 'sends each filter and includeReferrers on the count read, a time as a UTC instant', :aggregate_failures do
      stub_repository_and_image_reads
      count_read = stub_count_read(query: {
        include_referrers: 'true',
        created_after: '2026-10-28T09:15:30.250000Z', created_before: '2026-11-27T10:00:00.000000Z'
      })

      post_count_query(createdAfter: '2026-10-28T11:15:30.25+02:00', createdBefore: '2026-11-27T10:00:00Z',
        includeReferrers: true)

      expect(count_read).to have_been_requested.once
      expect(graphql_errors).to be_nil
    end
  end

  context 'when the count read fails' do
    before do
      allow(Gitlab::ErrorTracking).to receive(:log_exception)
    end

    it 'tracks a failure the client does not report, with its request_id' do
      stub_repository_and_image_reads
      stub_count_read(status: 400, body: error_envelope(code: 'bad_request', request_id: 'req-400').to_json)

      post_count_query

      expect(Gitlab::ErrorTracking).to have_received(:log_exception)
        .with(an_instance_of(ArtifactRegistry::Client::ApiError), request_id: 'req-400').once
    end

    context 'with a failure the client reports when it raises it' do
      where(:case_name, :status, :error_class) do
        '401'                     | 401 | ArtifactRegistry::Client::AuthorizationError
        '403 with no reason code' | 403 | ArtifactRegistry::Client::AuthorizationError
        '429'                     | 429 | ArtifactRegistry::Client::UnavailableError
        '500'                     | 500 | ArtifactRegistry::Client::UnavailableError
      end

      with_them do
        it 'is tracked once, by the client' do
          stub_repository_and_image_reads
          stub_count_read(status: status, body: error_envelope(code: 'refused').to_json)

          post_count_query

          expect(Gitlab::ErrorTracking).to have_received(:log_exception)
            .with(an_instance_of(error_class), any_args).once
        end
      end
    end

    it 'tracks a refusal raised before any request, which the client does not report' do
      stub_repository_and_image_reads
      allow_next_instance_of(ArtifactRegistry::Client) do |client|
        allow(client).to receive(:manifests_count)
          .and_raise(ArtifactRegistry::Client::AuthorizationError, 'No Artifact Registry credential was obtained')
      end

      post_count_query

      expect(Gitlab::ErrorTracking).to have_received(:log_exception)
        .with(an_instance_of(ArtifactRegistry::Client::AuthorizationError), any_args).once
    end

    it 'does not track a 403 that names a namespace state', :aggregate_failures do
      stub_repository_and_image_reads
      count_read = stub_count_read(status: 403, body: error_envelope(code: 'namespace_suspended').to_json)

      post_count_query

      expect(count_read).to have_been_requested.once
      expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
    end
  end

  # One count read per operation: a second selection would be a second Artifact Registry request.
  context 'when one operation selects the count twice under aliases' do
    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!, $imageId: ID!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              image(id: $imageId) {
                id
                withoutReferrers: matchingManifestsCount { count }
                withReferrers: matchingManifestsCount(includeReferrers: true) { count }
              }
            }
          }
        }
      QUERY
    end

    it 'rejects the second selection and issues one count read, not two', :aggregate_failures do
      stub_repository_and_image_reads
      stub_request(:get, count_url).with(query: hash_including({}))
        .to_return(status: 200, body: { count: 42, has_more: false }.to_json, headers: json_headers)

      post_count_query

      expect_graphql_errors_to_include(/can be requested only for 1/)
      expect(a_request(:get, %r{\A#{Regexp.escape(count_url)}})).to have_been_made.once
    end
  end

  # The image type is also the images list element, where a count per row would be a request per row.
  context 'when the count is selected on every row of the images list' do
    let(:other_image_id) { 'f6a7b8c9-0000-0000-0000-000000000000' }
    let(:images_url) { "#{repository_url}/#{format}/images" }

    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              images(first: 2) {
                nodes {
                  id
                  matchingManifestsCount { count }
                }
              }
            }
          }
        }
      QUERY
    end

    it 'rejects the second row and issues one count read', :aggregate_failures do
      stub_request(:get, repository_url).to_return(status: 200, body: repository_body.to_json, headers: json_headers)
      stub_request(:get, images_url).with(query: { limit: '2' }).to_return(
        status: 200, body: [image_body, { 'id' => other_image_id, 'name' => 'payment-core' }].to_json,
        headers: json_headers
      )
      stub_request(:get, %r{\A#{Regexp.escape(images_url)}/[^/]+/manifests/count})
        .to_return(status: 200, body: { count: 42, has_more: false }.to_json, headers: json_headers)

      post_graphql(query, current_user: organization_user,
        variables: { id: organization.to_global_id.to_s, name: repository_name })

      expect_graphql_errors_to_include(/can be requested only for 1/)
      expect(a_request(:get, %r{/manifests/count})).to have_been_made.once
    end
  end

  context 'when the artifact_registry_ui feature flag is disabled' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'resolves null without building a client or reading the count', :aggregate_failures do
      count_read = stub_count_read

      expect(ArtifactRegistry::Client).not_to receive(:new)

      post_count_query

      expect(graphql_dig_at(graphql_data, :organization, :artifact_registry_repository)).to be_nil
      expect(count_read).not_to have_been_requested
      expect(graphql_errors).to be_nil
    end
  end
end
