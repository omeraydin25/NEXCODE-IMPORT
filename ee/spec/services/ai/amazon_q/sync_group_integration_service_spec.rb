# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::AmazonQ::SyncGroupIntegrationService, feature_category: :ai_agents do
  let_it_be_with_reload(:group) { create(:group) }

  subject(:service) { described_class.new(group) }

  context 'when Amazon Q is not connected' do
    let!(:integration) { create(:amazon_q_integration, instance: false, group: group, auto_review_enabled: true) }

    before do
      group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
    end

    it 'does nothing' do
      expect(PropagateIntegrationWorker).not_to receive(:perform_async)

      expect(service.execute).to be_success
      expect(integration.reload.auto_review_enabled).to be(true)
    end
  end

  context 'when Amazon Q is connected' do
    before do
      allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
    end

    context 'without an integration row' do
      it 'succeeds without propagating' do
        expect(PropagateIntegrationWorker).not_to receive(:perform_async)

        expect(service.execute).to be_success
      end
    end

    context 'when the row already matches the saved availability' do
      let!(:integration) { create(:amazon_q_integration, instance: false, group: group) }

      it 'does not write the row or propagate' do
        expect(PropagateIntegrationWorker).not_to receive(:perform_async)

        expect { service.execute }.not_to change { integration.reload.updated_at }
      end
    end

    context 'when the group is never_on and the row still says auto review is on' do
      let!(:integration) { create(:amazon_q_integration, instance: false, group: group, auto_review_enabled: true) }

      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
      end

      it 'switches the row off and propagates it' do
        expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)

        expect(service.execute).to be_success

        expect(integration.reload).to have_attributes(availability: 'never_on', auto_review_enabled: false)
      end
    end

    context 'when the group is always_on' do
      let!(:integration) do
        create(:amazon_q_integration, instance: false, group: group, availability: 'default_off')
      end

      before do
        group.namespace_settings.update!(duo_features_enabled: true, lock_duo_features_enabled: true)
      end

      it 'writes default_on, since Amazon Q has no always_on, and propagates' do
        expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)

        expect(service.execute).to be_success

        expect(integration.reload.availability).to eq('default_on')
      end
    end

    context 'when the row fails to save' do
      let!(:integration) { create(:amazon_q_integration, instance: false, group: group, auto_review_enabled: true) }

      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
        allow(group).to receive(:amazon_q_integration).and_return(integration)
        allow(integration).to receive(:update).and_return(false)
        integration.errors.add(:base, 'boom')
      end

      it 'returns an error and does not propagate' do
        expect(PropagateIntegrationWorker).not_to receive(:perform_async)

        response = service.execute

        expect(response).to be_error
        expect(response.message).to eq('boom')
      end
    end

    context 'when the group is default_off and the row says auto review is on' do
      let!(:integration) { create(:amazon_q_integration, instance: false, group: group, auto_review_enabled: true) }

      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
      end

      it 'switches auto review off' do
        expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)

        expect(service.execute).to be_success

        expect(integration.reload).to have_attributes(availability: 'default_off', auto_review_enabled: false)
      end
    end
  end
end
