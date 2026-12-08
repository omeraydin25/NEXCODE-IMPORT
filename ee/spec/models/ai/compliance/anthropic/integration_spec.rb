# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Compliance::Anthropic::Integration, feature_category: :compliance_management do
  subject(:integration) { build(:ai_compliance_anthropic_integration) }

  describe 'associations' do
    it { is_expected.to belong_to(:namespace).class_name('::Group').required }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:api_key) }
    it { is_expected.to validate_length_of(:api_key).is_at_most(510) }
    it { is_expected.to validate_length_of(:anthropic_organization_uuid).is_at_most(255) }
    it { is_expected.to validate_length_of(:list_cursor).is_at_most(2048) }
    it { is_expected.to validate_length_of(:last_error).is_at_most(1024) }

    it 'allows only one integration per namespace' do
      existing = create(:ai_compliance_anthropic_integration)
      duplicate = build(:ai_compliance_anthropic_integration, namespace: existing.namespace)

      expect(duplicate).to be_invalid
      expect(duplicate.errors[:namespace_id]).to include('has already been taken')
    end

    context 'when the namespace is a subgroup' do
      it 'is invalid' do
        integration.namespace = build(:group, :nested)

        expect(integration).to be_invalid
        expect(integration.errors[:namespace]).to include('must be a top-level group.')
      end
    end

    context 'when the namespace is a top-level group' do
      it { is_expected.to be_valid }
    end
  end

  describe 'scopes' do
    describe '.enabled' do
      it 'returns only enabled integrations' do
        enabled = create(:ai_compliance_anthropic_integration, enabled: true)
        create(:ai_compliance_anthropic_integration)

        expect(described_class.enabled).to contain_exactly(enabled)
      end
    end

    describe '.for_namespaces' do
      it 'returns integrations for the given namespaces' do
        integration = create(:ai_compliance_anthropic_integration)
        create(:ai_compliance_anthropic_integration)

        expect(described_class.for_namespaces([integration.namespace_id])).to contain_exactly(integration)
      end
    end
  end

  describe 'defaults' do
    it 'starts disabled, with no failures and no disabled reason' do
      expect(integration.enabled).to be(false)
      expect(integration.consecutive_failure_count).to eq(0)
      expect(integration.disabled_reason).to be_nil
    end

    it 'has never synced' do
      expect(integration.last_successful_sync_at).to be_nil
    end
  end

  describe 'disabled_reason' do
    it 'defines the reasons GitLab can disable the integration itself' do
      expect(described_class.disabled_reasons.keys)
        .to contain_exactly('invalid_key', 'local_sessions_unavailable', 'repeated_failures')
    end

    it 'round-trips a reason' do
      integration.disabled_reason = :invalid_key
      integration.save!

      expect(integration.reload.disabled_reason).to eq('invalid_key')
      expect(integration).to be_disabled_reason_invalid_key
    end
  end

  describe 'sync state', :freeze_time do
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:persisted) do
      create(:ai_compliance_anthropic_integration, namespace: group, enabled: true)
    end

    let(:loaded) { described_class.find(persisted.id) }
    let(:error_message) { 'Compliance API request failed' }

    shared_examples 'a sync write skipped for a stale record' do
      context 'when an owner saved a new key after the record was loaded' do
        before do
          loaded
          persisted.update!(api_key: 'sk-ant-api01-new-key', consecutive_failure_count: 0, last_error: nil)
        end

        it "keeps the owner's change and records no audit event", :aggregate_failures do
          expect { expect(write).to be(false) }.not_to change { AuditEventReader.count }

          expect(persisted.reload).to have_attributes(enabled: true, disabled_reason: nil, last_error: nil)
        end
      end

      context 'when the integration was disabled after the record was loaded' do
        before do
          loaded
          persisted.update!(enabled: false)
        end

        it 'leaves it as it is and records no audit event', :aggregate_failures do
          expect { expect(write).to be(false) }.not_to change { AuditEventReader.count }

          expect(persisted.reload).to have_attributes(enabled: false, disabled_reason: nil, last_error: nil)
        end
      end

      it 'locks the row before writing' do
        expect(loaded).to receive(:lock!).and_call_original

        write
      end
    end

    shared_examples 'an integration disabled by the sync' do |reason|
      it 'disables the integration with the reason', :aggregate_failures do
        expect(write).to be(true)

        expect(persisted.reload).to have_attributes(enabled: false, disabled_reason: reason, last_error: error_message)
      end

      it 'records a system audit event with the reason', :aggregate_failures do
        expect { write }.to change { AuditEventReader.count }.by(1)

        expect(AuditEventReader.last).to have_attributes(
          author_id: ::Gitlab::Audit::UnauthenticatedAuthor.new.id,
          author_name: '(System)',
          entity_type: 'Group',
          entity_id: group.id
        )
        expect(AuditEventReader.last.details).to include(
          event_name: 'anthropic_compliance_integration_updated',
          custom_message: "Disabled Anthropic Compliance integration (#{reason})"
        )
      end
    end

    describe '#record_sync_success!' do
      it 'records when the walk started and clears the failure state' do
        persisted.update!(consecutive_failure_count: 3, last_error: error_message)

        loaded.record_sync_success!(1.hour.ago.utc.iso8601)

        expect(persisted.reload).to have_attributes(
          last_successful_sync_at: 1.hour.ago, consecutive_failure_count: 0, last_error: nil
        )
      end
    end

    describe '#record_sync_outage!' do
      it 'saves the error without counting a failure' do
        persisted.update!(consecutive_failure_count: 3)

        loaded.record_sync_outage!(error_message)

        expect(persisted.reload).to have_attributes(consecutive_failure_count: 3, last_error: error_message)
      end

      it 'truncates the error to the column limit' do
        loaded.record_sync_outage!('x' * 2000)

        expect(persisted.reload.last_error.length).to eq(described_class::LAST_ERROR_MAX_LENGTH)
      end

      context 'when the integration no longer passes validation' do
        it 'still saves the error' do
          persisted.update_column(:namespace_id, create(:group, parent: group).id)

          loaded.record_sync_outage!(error_message)

          expect(persisted.reload.last_error).to eq(error_message)
        end
      end
    end

    describe '#record_sync_failure!' do
      subject(:write) { loaded.record_sync_failure!(error_message) }

      it 'counts the failure and keeps the integration enabled', :aggregate_failures do
        expect { expect(write).to be(false) }.not_to change { AuditEventReader.count }

        expect(persisted.reload).to have_attributes(
          enabled: true, disabled_reason: nil, consecutive_failure_count: 1, last_error: error_message
        )
      end

      it 'counts from the stored count, not the loaded one' do
        loaded
        persisted.update!(consecutive_failure_count: 2)

        write

        expect(persisted.reload.consecutive_failure_count).to eq(3)
      end

      it 'truncates the error to the column limit' do
        loaded.record_sync_failure!('x' * 2000)

        expect(persisted.reload.last_error.length).to eq(described_class::LAST_ERROR_MAX_LENGTH)
      end

      it_behaves_like 'a sync write skipped for a stale record'

      context 'when the failure leaves the count one short of the threshold' do
        before do
          persisted.update!(consecutive_failure_count: described_class::MAX_CONSECUTIVE_FAILURES - 2)
        end

        it 'keeps the integration enabled' do
          expect(write).to be(false)

          expect(persisted.reload).to have_attributes(enabled: true, consecutive_failure_count: 4)
        end
      end

      context 'when the failure reaches the threshold' do
        before do
          persisted.update!(consecutive_failure_count: described_class::MAX_CONSECUTIVE_FAILURES - 1)
        end

        it_behaves_like 'an integration disabled by the sync', 'repeated_failures'
        it_behaves_like 'a sync write skipped for a stale record'

        it 'records the failure count' do
          write

          expect(persisted.reload.consecutive_failure_count).to eq(described_class::MAX_CONSECUTIVE_FAILURES)
        end
      end

      context 'when the integration no longer passes validation' do
        before do
          persisted.update_column(:namespace_id, create(:group, parent: group).id)
        end

        it 'still counts the failure and keeps the integration enabled', :aggregate_failures do
          expect(write).to be(false)

          expect(persisted.reload).to have_attributes(
            enabled: true, consecutive_failure_count: 1, last_error: error_message
          )
        end

        context 'when the failure reaches the threshold' do
          before do
            persisted.update_column(:consecutive_failure_count, described_class::MAX_CONSECUTIVE_FAILURES - 1)
          end

          it 'still disables the integration and records an audit event', :aggregate_failures do
            expect { expect(write).to be(true) }.to change { AuditEventReader.count }.by(1)

            expect(persisted.reload).to have_attributes(enabled: false, disabled_reason: 'repeated_failures')
          end
        end
      end
    end

    describe '#disable_by_sync!' do
      subject(:write) { loaded.disable_by_sync!(:invalid_key, error_message) }

      it_behaves_like 'an integration disabled by the sync', 'invalid_key'
      it_behaves_like 'a sync write skipped for a stale record'

      it 'leaves the failure count unchanged' do
        persisted.update!(consecutive_failure_count: 2)

        expect { write }.not_to change { persisted.reload.consecutive_failure_count }
      end

      it 'updates the timestamp' do
        persisted.update_column(:updated_at, 1.day.ago)

        expect { write }.to change { persisted.reload.updated_at }.to(Time.current)
      end

      context 'when the integration no longer passes validation' do
        before do
          persisted.update_column(:namespace_id, create(:group, parent: group).id)
        end

        it 'still disables the integration and records an audit event', :aggregate_failures do
          expect { expect(write).to be(true) }.to change { AuditEventReader.count }.by(1)

          expect(persisted.reload).to have_attributes(enabled: false, disabled_reason: 'invalid_key')
        end
      end
    end
  end

  describe 'api_key encryption' do
    it 'does not persist the key in plaintext' do
      integration.save!

      ciphertext = described_class.connection.select_value(
        "SELECT api_key FROM #{described_class.table_name} WHERE id = #{integration.id}"
      )

      expect(ciphertext).not_to include('sk-ant-api01-test-key')
      expect(integration.reload.api_key).to eq('sk-ant-api01-test-key')
    end
  end
end
