# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::ReanchorBillingAnchorService, :clean_gitlab_redis_shared_state,
  :enable_admin_mode, feature_category: :artifact_registry do
  let_it_be_with_reload(:organization) { create(:organization) }
  let_it_be(:billing_group) { create(:group, organization: organization) }
  let_it_be(:mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
  let_it_be(:previous_billing_group) { create(:group) }

  let(:actor) { build_stubbed(:admin) }
  let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential) }
  let(:client) { instance_double(ArtifactRegistry::Client) }
  let(:reanchored_namespace) { instance_double(ArtifactRegistry::Namespace, id: mapping.ar_namespace_id) }

  subject(:execute) { run_service }

  def run_service(org = organization)
    described_class.new(organization: org, current_user: actor, service_credential: service_credential).execute
  end

  def stored_namespace(billing_entity_id:, uuid: mapping.ar_namespace_id, billing_entity_type: 'top_level_group')
    instance_double(ArtifactRegistry::Namespace, id: uuid, billing_entity_type: billing_entity_type,
      billing_entity_id: billing_entity_id)
  end

  before do
    allow(ArtifactRegistry::Client).to receive(:new).with(service_credential: service_credential).and_return(client)
    allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
      .and_return(stored_namespace(billing_entity_id: previous_billing_group.id))
    allow(client).to receive(:reanchor_billing_anchor).and_return(reanchored_namespace)
  end

  describe '#execute' do
    context 'when the actor is not an administrator' do
      let(:actor) { build_stubbed(:user) }

      it 'refuses without any client call', :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:unauthorized)
        expect(client).not_to have_received(:namespace)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when the stored pair names a group other than the only top-level group',
      :saas_artifact_registry_group_billing_anchor do
      it 'reads the namespace and re-anchors it to the only top-level group, naming the actor', :aggregate_failures do
        expect(execute).to be_success
        expect(client).to have_received(:namespace).with(uuid: mapping.ar_namespace_id)
        expect(client).to have_received(:reanchor_billing_anchor).once.with(
          uuid: mapping.ar_namespace_id,
          billing_entity_type: 'top_level_group',
          billing_entity_id: billing_group.id,
          actor_user_id: actor.id
        )
      end
    end

    context 'when the stored pair carries the only top-level group under another payer type',
      :saas_artifact_registry_group_billing_anchor do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
          .and_return(stored_namespace(billing_entity_type: 'group', billing_entity_id: billing_group.id))
      end

      it 're-anchors it, because the pair differs', :aggregate_failures do
        expect(execute).to be_success
        expect(client).to have_received(:reanchor_billing_anchor).once.with(
          uuid: mapping.ar_namespace_id,
          billing_entity_type: 'top_level_group',
          billing_entity_id: billing_group.id,
          actor_user_id: actor.id
        )
      end
    end

    context 'when the stored namespace carries no billing pair', :saas_artifact_registry_group_billing_anchor do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
          .and_return(stored_namespace(billing_entity_type: nil, billing_entity_id: nil))
      end

      it 're-anchors it to the only top-level group, because an absent pair differs', :aggregate_failures do
        expect(execute).to be_success
        expect(client).to have_received(:reanchor_billing_anchor).once.with(
          uuid: mapping.ar_namespace_id,
          billing_entity_type: 'top_level_group',
          billing_entity_id: billing_group.id,
          actor_user_id: actor.id
        )
      end
    end

    context 'when the stored pair already names the only top-level group',
      :saas_artifact_registry_group_billing_anchor do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
          .and_return(stored_namespace(billing_entity_id: billing_group.id))
      end

      it 'succeeds without a re-anchor call', :aggregate_failures do
        expect(execute).to be_success
        expect(client).to have_received(:namespace).with(uuid: mapping.ar_namespace_id)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when the stored pair holds the instance placeholder' do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
          .and_return(stored_namespace(billing_entity_id: 2_147_483_647))
      end

      it 'succeeds without a re-anchor call', :aggregate_failures do
        expect(execute).to be_success
        expect(execute.message).to eq('Billing anchor is the instance placeholder; no re-anchor is sent.')
        expect(client).to have_received(:namespace).with(uuid: mapping.ar_namespace_id)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end

      context 'on GitLab.com', :saas_artifact_registry_group_billing_anchor do
        it 'still sends no re-anchor to the only top-level group', :aggregate_failures do
          expect(execute).to be_success
          expect(client).to have_received(:namespace).with(uuid: mapping.ar_namespace_id)
          expect(client).not_to have_received(:reanchor_billing_anchor)
        end
      end
    end

    context 'when the organization has no top-level group', :saas_artifact_registry_group_billing_anchor do
      let_it_be(:empty_organization) { create(:organization) }

      before_all do
        create(:artifact_registry_namespace_mapping, organization: empty_organization)
      end

      it 'refuses without any client call', :aggregate_failures do
        result = run_service(empty_organization)

        expect(result).to be_error
        expect(result.reason).to eq(:no_billing_anchor)
        expect(client).not_to have_received(:namespace)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when the organization has several top-level groups', :saas_artifact_registry_group_billing_anchor do
      before do
        create(:group, organization: organization)
      end

      it 'refuses without any client call', :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:multiple_billing_anchors)
        expect(client).not_to have_received(:namespace)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when not on GitLab.com (Self-Managed or Dedicated)' do
      let(:placeholder_billing_entity_id) { 2_147_483_647 }

      shared_examples 'a re-anchor to the placeholder pair' do
        it 'reads the namespace and re-anchors it to the placeholder pair, naming the actor', :aggregate_failures do
          expect(execute).to be_success
          expect(client).to have_received(:namespace).with(uuid: mapping.ar_namespace_id)
          expect(client).to have_received(:reanchor_billing_anchor).once.with(
            uuid: mapping.ar_namespace_id,
            billing_entity_type: 'top_level_group',
            billing_entity_id: placeholder_billing_entity_id,
            actor_user_id: actor.id
          )
        end
      end

      context 'and the stored pair names a group other than the only top-level group' do
        it_behaves_like 'a re-anchor to the placeholder pair'
      end

      context 'and the stored pair names the only top-level group' do
        before do
          allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
            .and_return(stored_namespace(billing_entity_id: billing_group.id))
        end

        it_behaves_like 'a re-anchor to the placeholder pair'
      end

      context 'and the stored namespace carries no billing pair' do
        before do
          allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
            .and_return(stored_namespace(billing_entity_type: nil, billing_entity_id: nil))
        end

        it_behaves_like 'a re-anchor to the placeholder pair'
      end

      context 'and the stored pair carries the placeholder ID under another payer type' do
        before do
          allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
            .and_return(stored_namespace(billing_entity_type: 'group',
              billing_entity_id: placeholder_billing_entity_id))
        end

        it_behaves_like 'a re-anchor to the placeholder pair'
      end

      context 'and the organization has several top-level groups' do
        before do
          create(:group, organization: organization)
        end

        it_behaves_like 'a re-anchor to the placeholder pair'
      end

      context 'and the organization has no top-level group' do
        let_it_be(:empty_organization) { create(:organization) }
        let_it_be(:empty_mapping) { create(:artifact_registry_namespace_mapping, organization: empty_organization) }

        before do
          allow(client).to receive(:namespace).with(uuid: empty_mapping.ar_namespace_id)
            .and_return(stored_namespace(uuid: empty_mapping.ar_namespace_id,
              billing_entity_id: previous_billing_group.id))
        end

        it 're-anchors the namespace to the placeholder pair instead of refusing', :aggregate_failures do
          result = run_service(empty_organization)

          expect(result).to be_success
          expect(client).to have_received(:reanchor_billing_anchor).once.with(
            uuid: empty_mapping.ar_namespace_id,
            billing_entity_type: 'top_level_group',
            billing_entity_id: placeholder_billing_entity_id,
            actor_user_id: actor.id
          )
        end
      end
    end

    context 'when logging the re-anchor request' do
      let(:logger) { instance_double(ArtifactRegistry::Logger) }
      let(:base_log_fields) do
        {
          message: 'reanchor_billing_anchor request',
          Labkit::Fields::CLASS_NAME => described_class.name,
          Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
          Labkit::Fields::GL_USER_ID => actor.id,
          ar_namespace_id: mapping.ar_namespace_id
        }
      end

      before do
        allow(ArtifactRegistry::Logger).to receive(:build).and_return(logger)
        allow(logger).to receive(:info)
      end

      context 'on GitLab.com', :saas_artifact_registry_group_billing_anchor do
        it 'logs the group target as the billing entity and the root namespace' do
          execute

          expect(logger).to have_received(:info).with(
            hash_including(
              **base_log_fields,
              billing_entity_id: billing_group.id,
              Labkit::Fields::GL_ROOT_NAMESPACE_ID => billing_group.id
            )
          )
        end
      end

      context 'when not on GitLab.com' do
        it 'logs the placeholder as the billing entity without a root namespace', :aggregate_failures do
          execute

          expect(logger).to have_received(:info).with(
            hash_including(**base_log_fields, billing_entity_id: 2_147_483_647)
          )
          expect(logger).to have_received(:info).once
          expect(logger).to have_received(:info).with(hash_not_including(Labkit::Fields::GL_ROOT_NAMESPACE_ID))
        end
      end
    end

    context 'when the organization has no Artifact Registry namespace' do
      let_it_be(:unactivated_organization) { create(:organization) }

      before_all do
        create(:group, organization: unactivated_organization)
      end

      it 'refuses without any client call', :aggregate_failures do
        result = run_service(unactivated_organization)

        expect(result).to be_error
        expect(result.reason).to eq(:not_activated)
        expect(client).not_to have_received(:namespace)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when AR no longer knows the mapped namespace' do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id).and_return(nil)
      end

      it 'refuses without a re-anchor call', :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:namespace_not_found)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when reading the namespace fails' do
      before do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('registry timed out', status: 503))
      end

      it 'surfaces :service_unavailable without a re-anchor call', :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:service_unavailable)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'when AR refuses the re-anchor' do
      before do
        allow(client).to receive(:reanchor_billing_anchor)
          .and_raise(ArtifactRegistry::Client::ApiError.new('actor_user_id is invalid', status: 422,
            code: 'unprocessable_entity'))
      end

      it "surfaces :api_error carrying AR's message", :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:api_error)
        expect(execute.message).to include('actor_user_id is invalid')
      end
    end

    context 'when AR is unavailable for the re-anchor' do
      before do
        allow(client).to receive(:reanchor_billing_anchor)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('service unavailable', status: 503))
      end

      it 'surfaces :service_unavailable' do
        expect(execute).to be_error
        expect(execute.reason).to eq(:service_unavailable)
      end
    end

    context 'when AR refuses the service credential' do
      before do
        allow(client).to receive(:reanchor_billing_anchor)
          .and_raise(ArtifactRegistry::Client::AuthorizationError.new('unauthorized', status: 401))
      end

      it "surfaces :service_misconfigured carrying AR's message", :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:service_misconfigured)
        expect(execute.message).to include('unauthorized')
      end
    end

    context 'when the client is misconfigured' do
      before do
        allow(ArtifactRegistry::Client).to receive(:new).with(service_credential: service_credential)
          .and_raise(ArtifactRegistry::Client::ConfigurationError.new('invalid base URL'))
      end

      it 'surfaces :service_misconfigured without a re-anchor call', :aggregate_failures do
        expect(execute).to be_error
        expect(execute.reason).to eq(:service_misconfigured)
        expect(client).not_to have_received(:reanchor_billing_anchor)
      end
    end

    context 'with one re-anchor at a time per namespace' do
      it 'refuses a second re-anchor of the same namespace while the first is in flight', :aggregate_failures do
        nested = false
        concurrent = nil
        allow(client).to receive(:reanchor_billing_anchor) do
          unless nested
            nested = true
            concurrent = run_service
          end

          reanchored_namespace
        end

        expect(execute).to be_success
        expect(concurrent).to be_error
        expect(concurrent.reason).to eq(:reanchor_in_progress)
        expect(client).to have_received(:reanchor_billing_anchor).once
      end

      it 'refuses a second re-anchor that starts while the first reads the namespace', :aggregate_failures do
        nested = false
        concurrent = nil
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id) do
          unless nested
            nested = true
            concurrent = run_service
          end

          stored_namespace(billing_entity_id: previous_billing_group.id)
        end

        expect(execute).to be_success
        expect(concurrent).to be_error
        expect(concurrent.reason).to eq(:reanchor_in_progress)
        expect(client).to have_received(:reanchor_billing_anchor).once
      end

      context 'when another organization re-anchors its own namespace meanwhile',
        :saas_artifact_registry_group_billing_anchor do
        let_it_be(:other_organization) { create(:organization) }
        let_it_be(:other_billing_group) { create(:group, organization: other_organization) }
        let_it_be(:other_mapping) { create(:artifact_registry_namespace_mapping, organization: other_organization) }

        before do
          other_uuid = other_mapping.ar_namespace_id
          other_stored = stored_namespace(uuid: other_uuid, billing_entity_id: previous_billing_group.id)
          allow(client).to receive(:namespace).with(uuid: other_uuid).and_return(other_stored)
        end

        it 'lets the other namespace proceed', :aggregate_failures do
          nested = false
          concurrent = nil
          allow(client).to receive(:reanchor_billing_anchor) do
            unless nested
              nested = true
              concurrent = run_service(other_organization)
            end

            reanchored_namespace
          end

          expect(execute).to be_success
          expect(concurrent).to be_success
          expect(client).to have_received(:reanchor_billing_anchor)
            .with(hash_including(uuid: other_mapping.ar_namespace_id, billing_entity_id: other_billing_group.id))
        end
      end

      it 'lets a later re-anchor of the same namespace proceed once the first has finished', :aggregate_failures do
        expect(run_service).to be_success
        expect(run_service).to be_success
        expect(client).to have_received(:reanchor_billing_anchor).twice
      end

      it 'lets a later re-anchor of the same namespace proceed after the first failed', :aggregate_failures do
        allow(client).to receive(:reanchor_billing_anchor)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('service unavailable', status: 503))

        expect(run_service).to be_error

        allow(client).to receive(:reanchor_billing_anchor).and_return(reanchored_namespace)

        expect(run_service).to be_success
        expect(client).to have_received(:reanchor_billing_anchor).twice
      end
    end
  end

  describe 'LEASE_TIMEOUT' do
    it 'outlasts the worst-case client time of a re-anchor' do
      # The GET with its retries, plus one POST, each at the client's timeouts.
      requests = ArtifactRegistry::Transport::RETRY_OPTIONS[:max] + 2
      per_request = Gitlab::HTTP::DEFAULT_TIMEOUT_OPTIONS.values.sum.seconds

      expect(described_class::LEASE_TIMEOUT).to be > requests * per_request
    end
  end
end
