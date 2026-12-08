# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::BillingAnchor, feature_category: :artifact_registry do
  describe '.resolve' do
    subject(:resolve) { described_class.resolve(organization) }

    let_it_be(:organization) { create(:organization) }

    context 'when the organization has no top-level group' do
      it 'returns a no_billing_anchor error', :aggregate_failures do
        expect(resolve).to be_error
        expect(resolve.reason).to eq(:no_billing_anchor)
        expect(resolve.message).to eq(s_('ArtifactRegistry|Organization has no top-level groups.'))
      end
    end

    context 'when the organization has one top-level group' do
      let_it_be(:group) { create(:group, organization: organization) }

      before_all do
        create(:group, parent: group, organization: organization)
      end

      it 'returns that group, ignoring subgroups', :aggregate_failures do
        expect(resolve).to be_success
        expect(resolve.payload[:group]).to eq(group)
      end

      context 'when the organization has a second top-level group' do
        before do
          create(:group, organization: organization)
        end

        it 'returns a multiple_billing_anchors error', :aggregate_failures do
          expect(resolve).to be_error
          expect(resolve.reason).to eq(:multiple_billing_anchors)
          expect(resolve.message).to eq(s_('ArtifactRegistry|Organization has more than one top-level group.'))
        end
      end
    end
  end
end
