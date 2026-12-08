# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::EventStore::Subscriptions::ArtifactRegistrySubscriptions, feature_category: :artifact_registry do
  let(:store) do
    Gitlab::EventStore::Store.new do |store|
      described_class.new(store).register
    end
  end

  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }

  shared_examples 'queues the billing renewal worker' do
    it 'queues the billing renewal worker' do
      expect(ArtifactRegistry::BillingRenewalWorker).to receive(:perform_async)

      store.publish(event)
    end
  end

  shared_examples 'does not queue the billing renewal worker' do
    it 'does not queue the billing renewal worker' do
      expect(ArtifactRegistry::BillingRenewalWorker).not_to receive(:perform_async)

      store.publish(event)
    end
  end

  shared_examples 'a billing renewal subscription' do
    let(:event) { build_event.call(group.id) }

    context 'when the billing state driver flag is enabled for the organization' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: organization)
      end

      it_behaves_like 'queues the billing renewal worker'
    end

    context 'when the billing state driver flag is disabled' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: false)
      end

      it_behaves_like 'does not queue the billing renewal worker'
    end

    context 'when the namespace does not resolve to an organization' do
      let(:event) { build_event.call(non_existing_record_id) }

      it_behaves_like 'does not queue the billing renewal worker'
    end
  end

  context 'for GitlabSubscriptions::RenewedEvent' do
    let(:build_event) do
      ->(namespace_id) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: namespace_id }) }
    end

    it_behaves_like 'a billing renewal subscription'
  end

  context 'for GitlabSubscriptions::RenewedCloudEvent' do
    let(:build_event) do
      ->(namespace_id) do
        GitlabSubscriptions::RenewedCloudEvent.build(
          subscription: instance_double(GitlabSubscription, id: 1, namespace_id: namespace_id)
        )
      end
    end

    it_behaves_like 'a billing renewal subscription'
  end

  context 'for a group in the default organization that an organization links' do
    let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
    let_it_be(:organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: default_organization) }

    let(:event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: group.id }) }

    before_all do
      create(:organization_linked_group, organization: organization, group: group)
    end

    context 'when the billing state driver flag is enabled for the linking organization' do
      before do
        stub_feature_flags(artifact_registry_billing_state_driver: organization)
      end

      it_behaves_like 'queues the billing renewal worker'
    end
  end
end
