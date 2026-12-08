# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Deleting an Artifact Registry repository', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:current_organization) { create(:organization) }
  let_it_be(:current_user) { create(:organization_user, organization: current_organization).user }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: current_organization) }

  let(:slug) { 'resolved-handle' }
  let(:namespace) do
    ArtifactRegistry::Namespace.new('id' => namespace_mapping.ar_namespace_id, 'slug' => slug, 'status' => 'active')
  end

  let(:client) { instance_double(ArtifactRegistry::Client) }

  let(:input) { { 'name' => 'my-repo' } }

  let(:mutation) { graphql_mutation(:artifact_registry_repository_delete, input) }

  def mutation_response
    graphql_mutation_response(:artifact_registry_repository_delete)
  end

  context 'when the artifact_registry_ui flag is on' do
    before do
      # The organization is a let_it_be record that memoizes its client, so the
      # memo can carry a double from one example into the next. Clear it, then
      # stub Client.new to return this example's double.
      current_organization.clear_memoization(:artifact_registry_client)
      allow(ArtifactRegistry::Client).to receive(:new).and_return(client)
      allow(client).to receive(:namespace).with(uuid: namespace_mapping.ar_namespace_id).and_return(namespace)
    end

    it 'deletes the repository and returns no errors', :aggregate_failures do
      expect(client).to receive(:delete_repository).with(
        slug: slug,
        name: 'my-repo'
      ).and_return(true)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
    end

    context 'when Artifact Registry deletes the repository' do
      let(:expected_audit_details) do
        { custom_message: 'Deleted Artifact Registry repository my-repo', repository_name: 'my-repo' }
      end

      before do
        allow(client).to receive(:delete_repository).and_return(true)
      end

      it_behaves_like 'writes an Artifact Registry repository audit event', 'artifact_registry_repository_deleted'
    end

    context 'when the repository is already gone' do
      it 'succeeds and writes no audit event', :aggregate_failures do
        stub_licensed_features(admin_audit_log: true)
        allow(client).to receive(:delete_repository).and_return(false)

        expect { post_graphql_mutation(mutation, current_user: current_user) }
          .not_to change { AuditEvents::InstanceAuditEvent.count }
        expect(mutation_response['errors']).to be_empty
      end
    end

    context 'when called by the artifactCentralRepositoryDelete alias' do
      let(:mutation) { graphql_mutation(:artifact_central_repository_delete, input) }

      it 'deletes the repository through the alias', :aggregate_failures do
        expect(client).to receive(:delete_repository).with(slug: slug, name: 'my-repo').and_return(true)

        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_mutation_response(:artifact_central_repository_delete)['errors']).to be_empty
      end
    end

    context 'when Artifact Registry denies the delete (403)' do
      it 'writes no audit event' do
        stub_licensed_features(admin_audit_log: true)
        allow(client).to receive(:delete_repository)
          .and_raise(ArtifactRegistry::Client::AuthorizationError.new('forbidden', status: 403))

        expect { post_graphql_mutation(mutation, current_user: current_user) }
          .not_to change { AuditEvents::InstanceAuditEvent.count }
      end

      it 'renders a top-level ResourceNotAvailable' do
        allow(client).to receive(:delete_repository)
          .and_raise(ArtifactRegistry::Client::AuthorizationError.new('forbidden', status: 403))

        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_errors).to include(a_hash_including('message' => /don't have permission/))
      end
    end
  end

  context 'when the user cannot read the organization registry' do
    it 'raises a top-level ResourceNotAvailable and makes no client call', :aggregate_failures do
      expect(ArtifactRegistry::Client).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: non_member)

      expect(graphql_errors).to include(a_hash_including('message' => /don't have permission/))
    end
  end

  context 'when the artifact_registry_ui flag is off' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'raises a top-level ResourceNotAvailable and makes no client call', :aggregate_failures do
      expect(ArtifactRegistry::Client).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(graphql_errors).to include(a_hash_including('message' => /don't have permission/))
    end
  end
end
