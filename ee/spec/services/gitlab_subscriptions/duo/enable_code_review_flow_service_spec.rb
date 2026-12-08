# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Duo::EnableCodeReviewFlowService, feature_category: :dap_code_review do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- foundational flows are only seeded in the default organization
  let_it_be_with_reload(:owner) { create(:user) }
  let_it_be_with_reload(:namespace) { create(:group, creator: owner, organization: default_organization) }

  subject(:result) { described_class.new(namespace: namespace).execute }

  before_all do
    namespace.add_owner(owner)
  end

  before do
    allow(namespace).to receive_messages(
      root?: true,
      duo_features_enabled: true,
      duo_agent_platform_enabled: true,
      duo_foundational_flows_enabled: true
    )
  end

  shared_examples 'does not enable the flow' do
    it 'returns an error' do
      expect(result).to be_error
      expect(result.message).to eq('Cannot enable the Code Review flow for this namespace')
    end

    it 'does not enable the Code Review flow' do
      expect(::Ai::Catalog::Flows::SeedFoundationalFlowsService).not_to receive(:new)
      expect(::Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

      result
    end
  end

  describe '#execute' do
    context 'when the namespace is not a root namespace' do
      before do
        allow(namespace).to receive(:root?).and_return(false)
      end

      it_behaves_like 'does not enable the flow'
    end

    context 'when duo_features_enabled is false' do
      before do
        allow(namespace).to receive(:duo_features_enabled).and_return(false)
      end

      it_behaves_like 'does not enable the flow'
    end

    context 'when duo_agent_platform_enabled is false' do
      before do
        allow(namespace).to receive(:duo_agent_platform_enabled).and_return(false)
      end

      it_behaves_like 'does not enable the flow'
    end

    context 'when duo_foundational_flows_enabled is false' do
      before do
        allow(namespace).to receive(:duo_foundational_flows_enabled).and_return(false)
      end

      it_behaves_like 'does not enable the flow'
    end

    context 'when the namespace has no active owner' do
      before do
        owner.block!
      end

      it_behaves_like 'does not enable the flow'
    end

    context 'when enable_duo_code_review_by_default is not pending' do
      before do
        namespace.namespace_settings.enable_duo_code_review_by_default_never!
      end

      it 'returns success without enabling the flow' do
        expect(Ai::Catalog::Flows::SeedFoundationalFlowsService).not_to receive(:new)

        expect(result).to be_success
      end
    end

    context 'when enable_duo_code_review_by_default is pending' do
      let(:sync_result) { ServiceResponse.success(payload: { failures: [] }) }

      before do
        namespace.namespace_settings.enable_duo_code_review_by_default_pending!

        allow_next_instance_of(
          Ai::Catalog::Flows::SyncFoundationalFlowsService, namespace, current_user: owner
        ) do |service|
          allow(service).to receive(:execute).and_return(sync_result)
        end
      end

      context 'when all steps succeed' do
        it 'cascades the settings as the namespace owner' do
          expect(Ai::CascadeDuoSettingsService).to receive(:new)
            .with(a_hash_including(auto_duo_code_review_enabled: true), current_user: owner)
            .and_call_original

          result
        end

        it 'seeds foundational flows' do
          expect_next_instance_of(Ai::Catalog::Flows::SeedFoundationalFlowsService) do |service|
            expect(service).to receive(:execute).and_return(ServiceResponse.success)
          end

          result
        end

        it 'enables the Duo Code Review foundational flow' do
          expect { result }
            .to change { ::Ai::Catalog::EnabledFoundationalFlow.count }.by(1)

          enabled_flow = ::Ai::Catalog::EnabledFoundationalFlow.last
          expect(enabled_flow.namespace).to eq(namespace)
          expect(enabled_flow.catalog_item).to have_attributes(foundational_flow_reference: 'code_review/v1')
        end

        it 'enables automatic Duo Code Review' do
          expect { result }
            .to change { namespace.reload.namespace_settings.auto_duo_code_review_enabled }
            .to(true)
        end

        it 'clears the pending flag' do
          expect { result }
            .to change { namespace.namespace_settings.reload.enable_duo_code_review_by_default }
            .from('pending')
            .to('enabled')
        end
      end

      context 'when the Code Review flow is not provisioned' do
        let(:sync_result) { ServiceResponse.success(payload: { failures: [{ reason: :actor_not_allowed }] }) }

        it 'returns an error without enabling anything' do
          expect(Ai::CascadeDuoSettingsService).not_to receive(:new)
          expect { result }.not_to change { ::Ai::Catalog::EnabledFoundationalFlow.count }
          expect(result).to be_error
          expect(result.reason).to eq(:code_review_flow_not_provisioned)
          expect(namespace.namespace_settings.reload).to be_enable_duo_code_review_by_default_pending
        end
      end

      context 'when provisioning the Code Review flow raises an error' do
        before do
          allow_next_instance_of(
            Ai::Catalog::Flows::SyncFoundationalFlowsService, namespace, current_user: owner
          ) do |service|
            allow(service).to receive(:execute).and_raise(RuntimeError, 'Unexpected error')
          end
        end

        it 'returns an error without enabling anything' do
          expect { result }.not_to change { ::Ai::Catalog::EnabledFoundationalFlow.count }
          expect(result).to be_error
          expect(namespace.namespace_settings.reload).to be_enable_duo_code_review_by_default_pending
        end

        it 'restores the previous flow selection and returns the raised error' do
          previous_flow = create(:ai_catalog_item, :with_foundational_flow_reference, :public,
            organization: default_organization)
          create(:ai_catalog_enabled_foundational_flow, :for_namespace, namespace: namespace,
            catalog_item: previous_flow)

          expect(result.message).to eq('Unexpected error')
          expect(namespace.enabled_foundational_flow_records.reload.pluck(:catalog_item_id))
            .to contain_exactly(previous_flow.id)
        end
      end

      context 'when reading the current flow selection raises an error' do
        before do
          allow(namespace).to receive(:enabled_flow_catalog_item_ids).and_raise(RuntimeError, 'Unexpected error')
        end

        it 'returns the error without changing the flow selection' do
          expect(Ai::Catalog::FoundationalFlows::SyncService).not_to receive(:new)

          expect(result).to be_error
          expect(result.message).to eq('Unexpected error')
        end
      end

      context 'when an unexpected error is raised' do
        before do
          allow_next_instance_of(Ai::Catalog::Flows::SeedFoundationalFlowsService) do |service|
            allow(service).to receive(:execute).and_raise(RuntimeError, 'Unexpected error')
          end
        end

        it 'tracks the exception' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            an_instance_of(RuntimeError),
            namespace_id: namespace.id
          )

          result
        end

        it 'returns error with the exception message' do
          expect(result).to be_error
          expect(result.message).to eq('Unexpected error')
        end
      end
    end
  end
end
