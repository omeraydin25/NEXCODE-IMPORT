# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SupplyChain::Attestation, feature_category: :artifact_security do
  describe 'Geo replication', feature_category: :geo_replication do
    describe 'associations' do
      it 'has one verification state table class' do
        is_expected
          .to have_one(:supply_chain_attestation_state)
          .class_name('Geo::SupplyChainAttestationState')
          .inverse_of(:supply_chain_attestation)
          .autosave(false)
      end
    end

    include_examples 'a verifiable model for verification state' do
      let(:verifiable_model_record) { build(:supply_chain_attestation) }
      let(:unverifiable_model_record) { nil }
    end

    describe 'replication/verification' do
      let_it_be(:group_1) { create(:group, organization: create(:organization)) }
      let_it_be(:group_2) { create(:group, organization: create(:organization)) }
      let_it_be(:nested_group_1) { create(:group, parent: group_1) }
      let_it_be(:project_1) { create(:project, group: group_1) }
      let_it_be(:project_2) { create(:project, group: nested_group_1) }
      let_it_be(:project_3) { create(:project, group: group_2) }

      # Attestation for the root group
      let_it_be(:first_replicable_and_in_selective_sync) do
        create(:supply_chain_attestation, project: project_1)
      end

      # Attestation for a subgroup
      let_it_be(:second_replicable_and_in_selective_sync) do
        create(:supply_chain_attestation, project: project_2)
      end

      # Attestation for a subgroup and on object storage
      let_it_be(:third_replicable_on_object_storage_and_in_selective_sync) do
        RSpec::Mocks.with_temporary_scope do
          stub_supply_chain_attestation_object_storage(enabled: true)
          create(:supply_chain_attestation, :object_storage, project: project_1)
        end
      end

      # Attestation for a group not in selective sync
      let_it_be(:last_replicable_and_not_in_selective_sync) do
        create(:supply_chain_attestation, project: project_3)
      end

      include_examples 'Geo Framework selective sync behavior'
    end
  end
end
