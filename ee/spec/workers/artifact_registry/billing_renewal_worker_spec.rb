# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::BillingRenewalWorker, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
  let_it_be(:other_mapping) { create(:artifact_registry_namespace_mapping) }

  let(:client) { instance_double(ArtifactRegistry::Client, namespace: nil) }
  let(:renewed_event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: group.id }) }
  let(:renewed_cloud_event) do
    GitlabSubscriptions::RenewedCloudEvent.build(
      subscription: instance_double(GitlabSubscription, id: 1, namespace_id: group.id)
    )
  end

  before do
    allow(ArtifactRegistry::Client).to receive(:new).and_return(client)
  end

  def expect_renewal_step_for(expected_mapping, counts: {})
    expect(ArtifactRegistry::BillingStateDriverService).to receive(:new)
      .with(mode: :renewal, mappings: satisfy { |mappings| mappings.to_a == [expected_mapping] })
      .and_return(instance_double(ArtifactRegistry::BillingStateDriverService,
        execute: ServiceResponse.success(payload: { counts: counts })))
  end

  it_behaves_like 'subscribes to event' do
    let(:event) { renewed_event }
  end

  it_behaves_like 'subscribes to event' do
    let(:event) { renewed_cloud_event }
  end

  context 'when the billing state driver flag is off' do
    before do
      stub_feature_flags(artifact_registry_billing_state_driver: false)
    end

    it_behaves_like 'ignores the published event' do
      let(:event) { renewed_event }
    end

    it_behaves_like 'ignores the published event' do
      let(:event) { renewed_cloud_event }
    end
  end

  context 'when the billing state driver flag is on for one organization only' do
    let_it_be(:other_group) { create(:group, organization: create(:organization)) }

    before do
      stub_feature_flags(artifact_registry_billing_state_driver: organization)
    end

    it_behaves_like 'subscribes to event' do
      let(:event) { renewed_event }
    end

    it_behaves_like 'ignores the published event' do
      let(:event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: other_group.id }) }
    end
  end

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :sticky

  describe '#handle_event' do
    it 'runs the renewal step for the mapping of the organization the renewed namespace belongs to' do
      expect_renewal_step_for(mapping)

      consume_event(subscriber: described_class, event: renewed_event)
    end

    it 'reads the namespace from a RenewedCloudEvent the same way' do
      expect_renewal_step_for(mapping)

      consume_event(subscriber: described_class, event: renewed_cloud_event)
    end

    it 'logs the counts of the renewal step' do
      expect_renewal_step_for(mapping, counts: { unreadable_plan: 1 })

      worker = described_class.new
      expect(worker).to receive(:log_hash_metadata_on_done).with({ unreadable_plan: 1 })

      worker.handle_event(renewed_event)
    end

    context 'when the namespace no longer exists' do
      let(:renewed_event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: non_existing_record_id }) }

      it 'does nothing' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        expect { consume_event(subscriber: described_class, event: renewed_event) }.not_to raise_error
      end
    end

    context 'when the organization has no registry' do
      let_it_be(:other_group) { create(:group, organization: create(:organization)) }
      let(:renewed_event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: other_group.id }) }

      it 'does nothing' do
        expect(ArtifactRegistry::BillingStateDriverService).not_to receive(:new)

        consume_event(subscriber: described_class, event: renewed_event)
      end
    end

    context 'when the namespace is a group in the default organization that an organization links' do
      let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
      let_it_be(:linking_organization) { create(:organization) }
      let_it_be(:linked_group) { create(:group, organization: default_organization) }
      let_it_be(:linking_mapping) { create(:artifact_registry_namespace_mapping, organization: linking_organization) }

      let(:renewed_event) { GitlabSubscriptions::RenewedEvent.new(data: { namespace_id: linked_group.id }) }

      before_all do
        create(:organization_linked_group, organization: linking_organization, group: linked_group)
      end

      it 'runs the renewal step for the mappings of the linking organization' do
        expect_renewal_step_for(linking_mapping)

        consume_event(subscriber: described_class, event: renewed_event)
      end
    end
  end
end
