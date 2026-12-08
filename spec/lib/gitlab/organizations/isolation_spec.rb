# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Organizations::Isolation, feature_category: :organization do
  describe '.enabled?' do
    subject(:enabled?) { described_class.enabled? }

    let_it_be(:organization) { create(:organization) }

    context 'when data_isolation feature flag is disabled' do
      before do
        stub_feature_flags(data_isolation: false)
      end

      it { is_expected.to be false }
    end

    context 'when data_isolation feature flag is enabled' do
      before do
        stub_feature_flags(data_isolation: true)
      end

      context 'when Current.data_context is not set' do
        it { is_expected.to be false }

        context 'when Current.organization is isolated' do
          before do
            stub_current_organization(organization)
            allow(organization).to receive(:isolated?).and_return(true)
          end

          it { is_expected.to be false }
        end
      end

      context 'when Current.data_context has no organization' do
        before do
          stub_current_data_context
        end

        it { is_expected.to be false }
      end

      context 'when the home organization of the user is not isolated' do
        let_it_be(:user) { create(:user, organization: organization) }

        before do
          stub_current_data_context(user: user)
        end

        it 'is not enabled and does not return the user', :aggregate_failures do
          expect(enabled?).to be false
          expect(described_class.isolated_organization).to be_nil
        end
      end

      context 'when the organization of Current.data_context is not isolated' do
        before do
          stub_current_data_context(organization: organization)
          allow(organization).to receive(:isolated?).and_return(false)
        end

        it { is_expected.to be false }
      end

      context 'when the organization of Current.data_context is isolated' do
        before do
          stub_current_data_context(organization: organization)
          allow(organization).to receive(:isolated?).and_return(true)
        end

        it { is_expected.to be true }
      end

      context 'when the isolation state of the organization is not already loaded' do
        before do
          stub_current_data_context(
            organization: Organizations::Organization.find(create(:organization, :isolated).id)
          )
        end

        it 'does not deadlock on recursive calls', :aggregate_failures do
          expect { Project.find_by(id: non_existing_record_id) }.not_to raise_error
          expect(enabled?).to be true
        end
      end

      context 'when the home organization of the user is isolated' do
        let_it_be(:isolated_organization) { create(:organization, :isolated) }
        let_it_be(:user) { create(:user, organization: isolated_organization) }

        before do
          stub_current_data_context(organization: organization, user: user)
        end

        it 'does not deadlock on recursive calls' do
          expect { Project.find_by(id: non_existing_record_id) }.not_to raise_error
        end

        it 'is enabled for the home organization', :aggregate_failures do
          expect(enabled?).to be true
          expect(described_class.isolated_organization).to eq(isolated_organization)
        end
      end
    end

    context 'when data isolation is disabled for the block' do
      before do
        stub_feature_flags(data_isolation: true)
        stub_current_data_context(organization: organization)
        allow(organization).to receive(:isolated?).and_return(true)
      end

      it 'is false inside the block and true again outside it' do
        Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation do
          expect(described_class.enabled?).to be false
        end

        expect(described_class.enabled?).to be true
      end

      it 'does not affect .enabled_ignoring_context?, which the Arel strategy calls there' do
        Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation do
          expect(described_class.enabled_ignoring_context?).to be true
        end
      end

      it 'wins over allow_query_scoping', :request_store do
        described_class.allow_query_scoping do
          Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation do
            expect(described_class.enabled?).to be false
          end
        end
      end
    end

    context 'when checking data_isolation feature flag raises an error' do
      before do
        allow(Feature).to receive(:enabled?).and_raise(Exception)
      end

      it { is_expected.to be false }
    end
  end

  describe '.allow_query_scoping', :request_store do
    let_it_be(:organization) { create(:organization) }

    before do
      stub_feature_flags(data_isolation: false)
      stub_current_data_context(organization: organization)
      allow(organization).to receive(:isolated?).and_return(true)
    end

    it 'ignores the disabled feature flag inside the block' do
      expect(described_class.enabled?).to be false

      described_class.allow_query_scoping do
        expect(described_class.enabled?).to be true
      end

      expect(described_class.enabled?).to be false
    end

    it 'still applies the other checks' do
      allow(organization).to receive(:isolated?).and_return(false)

      described_class.allow_query_scoping do
        expect(described_class.enabled?).to be false
      end
    end

    it 'restores the previous state when the block raises' do
      expect do
        described_class.allow_query_scoping { raise 'boom' }
      end.to raise_error('boom')

      expect(described_class.enabled?).to be false
    end

    it 'nests' do
      described_class.allow_query_scoping do
        described_class.allow_query_scoping do
          expect(described_class.enabled?).to be true
        end

        expect(described_class.enabled?).to be true
      end

      expect(described_class.enabled?).to be false
    end

    it 'returns the value of the block' do
      expect(described_class.allow_query_scoping { :result }).to be :result
    end

    context 'without an active request store' do
      before do
        RequestStore.end!
        RequestStore.clear!
      end

      it 'does not open one for the block', :aggregate_failures do
        described_class.allow_query_scoping do
          expect(described_class.enabled?).to be true
          expect(RequestStore).not_to be_active
        end
      end

      it 'leaves what is already in the request store' do
        RequestStore.store[:kept] = true

        described_class.allow_query_scoping { nil }

        expect(RequestStore.store[:kept]).to be true
      end
    end
  end
end
