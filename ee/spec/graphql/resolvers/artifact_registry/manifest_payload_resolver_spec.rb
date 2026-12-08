# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::ManifestPayloadResolver, feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:organization_user, organization: organization).user }

  let(:format) { 'docker' }
  let(:repository_name) { 'container-images' }
  let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
  let(:digest) { "sha256:#{'1' * 64}" }
  let(:repository) { ArtifactRegistry::Repository.new('name' => repository_name, 'format' => format) }
  let(:presented_repository) { ArtifactRegistry::RepositoryPresenter.new(repository, organization: organization) }
  let(:manifest) do
    ArtifactRegistry::ManifestDetail.new('id' => 'm1000-0000-0000-0000-000000000000', 'digest' => digest)
  end

  let(:presented_manifest) do
    ArtifactRegistry::ManifestPresenter.new(manifest, repository: presented_repository, image_id: image_id)
  end

  # Binary, as the client hands back the bytes AR sent, with non-ASCII UTF-8 a transcoding read
  # would alter.
  let(:payload) { %({"annotations":{"title":"démo — デモ"}}\n).b }
  let(:client) { instance_double(ArtifactRegistry::Client, manifest_payload: payload) }
  let(:slug) { 'resolved-handle' }
  let(:registry) { ArtifactRegistry::NamespaceMapping::Registry.new(slug: slug, status: 'active') }
  let(:mapping) { instance_double(ArtifactRegistry::NamespaceMapping, registry: registry) }
  let(:logger) { instance_double(ArtifactRegistry::Logger, warn: nil) }

  before do
    allow(organization).to receive(:artifact_registry_client).with(current_user: current_user).and_return(client)
    allow(organization).to receive(:artifact_registry_namespace_mapping).and_return(mapping)
    allow(ArtifactRegistry::Logger).to receive(:build).and_return(logger)
  end

  def resolve_payload
    resolve(
      described_class,
      obj: presented_manifest,
      ctx: { current_user: current_user, skip_type_authorization: [:read_artifact_registry] }
    )
  end

  it 'returns a nullable string, so a payload it cannot serve resolves null', :aggregate_failures do
    expect(described_class.type.graphql_name).to eq('String')
    expect(described_class.type.non_null?).to be(false)
  end

  it 'reads the payload off the presenter context, with both the image id and the digest' do
    resolve_payload

    expect(client).to have_received(:manifest_payload)
      .with(slug: slug, repository_name: repository_name, format: format, image_id: image_id, digest: digest)
  end

  it 'returns the bytes unaltered, read as UTF-8', :aggregate_failures do
    result = resolve_payload

    expect(result.encoding).to eq(Encoding::UTF_8)
    expect(result.b).to eq(payload)
  end

  context 'when the repository is an OCI repository' do
    let(:format) { 'oci' }

    it "sends the repository's own format rather than inferring one" do
      resolve_payload

      expect(client).to have_received(:manifest_payload).with(a_hash_including(format: 'oci'))
    end
  end

  context 'when the client returns nil' do
    let(:payload) { nil }

    it 'resolves null without logging', :aggregate_failures do
      expect(resolve_payload).to be_nil
      expect(logger).not_to have_received(:warn)
    end
  end

  context 'when the payload is not valid UTF-8' do
    let(:payload) { %({"note":"do-not-log-me\xFF\xFE"}\n).b }

    it 'resolves null and logs the digest, the repository name and the image id, never the bytes',
      :aggregate_failures do
      lines = []
      allow(logger).to receive(:warn) { |line| lines << line }

      expect(resolve_payload).to be_nil
      # The exact line, so no extra key can carry any of the bytes.
      expect(lines).to contain_exactly(
        {
          message: 'Artifact Registry manifest payload is not valid UTF-8',
          Labkit::Fields::CLASS_NAME => described_class.name,
          Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
          repository_name: repository_name,
          image_id: image_id,
          digest: digest
        }
      )
    end
  end

  describe 'the per-request budget' do
    def resolve_twice
      Gitlab::SafeRequestStore.ensure_request_store { [resolve_payload, resolve_payload] }
    end

    it 'raises the call-count limit on a second selection without a second read', :aggregate_failures do
      first, second = resolve_twice

      expect(first.b).to eq(payload)
      expect(second).to be_a(Gitlab::Graphql::Errors::LimitError)
      expect(second.message).to include('payload')
      expect(client).to have_received(:manifest_payload).once
    end

    context 'when the first read fails' do
      before do
        allow(client).to receive(:manifest_payload)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('down', status: 503))
      end

      it 'still counts the failed read, so the second selection raises the limit', :aggregate_failures do
        first, second = resolve_twice

        expect(first).to be_a(Gitlab::Graphql::Errors::ArtifactRegistry::ServiceUnavailable)
        expect(second).to be_a(Gitlab::Graphql::Errors::LimitError)
        expect(client).to have_received(:manifest_payload).once
      end
    end

    context 'when the artifact_registry_ui feature flag is disabled' do
      before do
        stub_feature_flags(artifact_registry_ui: false)
      end

      it 'resolves both selections null without spending the budget or calling the client', :aggregate_failures do
        expect(resolve_twice).to eq([nil, nil])
        expect(client).not_to have_received(:manifest_payload)
      end
    end

    it 'gives each request its own budget' do
      Gitlab::SafeRequestStore.ensure_request_store { resolve_payload }
      Gitlab::SafeRequestStore.ensure_request_store { resolve_payload }

      expect(client).to have_received(:manifest_payload).twice
    end
  end
end
