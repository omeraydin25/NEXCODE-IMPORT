# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::Trial, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }

  let(:cdot_status) { Gitlab::SubscriptionPortal::ProductTrialResponse.new(state: :trial_eligible) }

  subject(:status) { described_class.new(organization).status }

  before do
    allow(Gitlab::SubscriptionPortal::Client).to receive(:product_trial).and_return(cdot_status)
  end

  describe '#status' do
    context 'on GitLab.com', :saas do
      context 'when the organization has one top-level group' do
        let_it_be(:group) { create(:group, organization: organization) }

        it 'reads the trial of the billing anchor group', :aggregate_failures do
          expect(status).to be_success
          expect(status.payload[:status]).to eq(cdot_status)
          expect(Gitlab::SubscriptionPortal::Client).to have_received(:product_trial).with(
            trial_type: :artifact_registry, timeout: described_class::STATUS_HTTP_TIMEOUT_SECONDS,
            namespace_id: group.id
          )
        end

        context 'when CustomersDot fails' do
          let(:error) { Gitlab::SubscriptionPortal::ProductTrialResponse::UnavailableError.new('down') }

          before do
            allow(Gitlab::SubscriptionPortal::Client).to receive(:product_trial).and_raise(error)
          end

          it 'tracks the error and returns unavailable', :aggregate_failures do
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(error, organization_id: organization.id)

            expect(status).to be_error
            expect(status.reason).to eq(:unavailable)
          end
        end
      end

      context 'when the organization has no billing anchor' do
        it 'returns the anchor error without calling CustomersDot', :aggregate_failures do
          expect(status).to be_error
          expect(status.reason).to eq(:no_billing_anchor)
          expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
        end
      end
    end

    context 'on GitLab Self-Managed' do
      before do
        create_current_license(cloud_licensing_enabled: true)
        stub_application_setting(uuid: 'instance-uuid')
      end

      context 'when the organization has no top-level groups' do
        it 'returns the anchor error without calling CustomersDot', :aggregate_failures do
          expect(status).to be_error
          expect(status.reason).to eq(:no_billing_anchor)
          expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
        end
      end

      context 'when the organization has no top-level groups and the instance has no license' do
        before do
          License.current.destroy!
        end

        it 'returns unavailable, not the anchor error', :aggregate_failures do
          expect(status).to be_error
          expect(status.reason).to eq(:unavailable)
          expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
        end
      end

      context 'when the organization has several top-level groups' do
        before do
          create_list(:group, 2, organization: organization)
        end

        it 'returns the anchor error without calling CustomersDot', :aggregate_failures do
          expect(status).to be_error
          expect(status.reason).to eq(:multiple_billing_anchors)
          expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
        end
      end

      context 'when the organization has one top-level group' do
        before do
          create(:group, organization: organization)
        end

        it 'reads the trial of the instance', :aggregate_failures do
          expect(status).to be_success
          expect(Gitlab::SubscriptionPortal::Client).to have_received(:product_trial).with(
            trial_type: :artifact_registry, timeout: described_class::STATUS_HTTP_TIMEOUT_SECONDS,
            instance_id: 'instance-uuid'
          )
        end

        context 'when the instance has no license' do
          before do
            License.current.destroy!
          end

          it 'returns unavailable without calling CustomersDot', :aggregate_failures do
            expect(status).to be_error
            expect(status.reason).to eq(:unavailable)
            expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
          end
        end

        context 'when the instance has an offline license' do
          before do
            create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
          end

          it 'returns unavailable without calling CustomersDot', :aggregate_failures do
            expect(status).to be_error
            expect(status.reason).to eq(:unavailable)
            expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
          end
        end

        context 'when the instance has no UUID' do
          before do
            stub_application_setting(uuid: nil)
          end

          it 'returns unavailable without calling CustomersDot', :aggregate_failures do
            expect(status).to be_error
            expect(status.reason).to eq(:unavailable)
            expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
          end
        end
      end
    end
  end
end
