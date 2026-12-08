# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::IamReplication::BulkDrainWorker, feature_category: :system_access do
  let_it_be(:organization) { create(:organization) }

  let(:entity_type) { 'oauth_access_token' }
  let(:replicator) do
    instance_double(Authn::IamReplication::OauthAccessTokenReplicator, bulk_deliver: :delivered)
  end

  subject(:worker) { described_class.new }

  before do
    allow(::Authn::IamAuthService).to receive(:enabled?).and_return(true)
    allow(Authn::IamReplication::OauthAccessTokenReplicator).to receive(:new).and_return(replicator)
  end

  def delete_row(source_id: 5, **attributes)
    create(:iam_outbox, organization: organization, entity_type: entity_type, entity_id: source_id,
      event_type: :delete, payload: { 'owning_cell_id' => 1, 'source_id' => source_id }, **attributes)
  end

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :sticky

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [entity_type, [delete_row.id]] }

    it 'sends once across repeated runs and marks the row delivered', :aggregate_failures do
      perform_idempotent_work

      expect(replicator).to have_received(:bulk_deliver).once
      expect(Authn::IamOutbox.l0_undelivered).to be_empty
    end
  end

  describe '#perform' do
    it 'sends the pending rows of the job in one call and marks them delivered', :aggregate_failures do
      rows = [delete_row(source_id: 5), delete_row(source_id: 6)]

      worker.perform(entity_type, rows.map(&:id))

      expect(replicator).to have_received(:bulk_deliver).once.with(match_array(rows))
      expect(Authn::IamOutbox.id_in(rows).l0_undelivered).to be_empty
    end

    it 'leaves rows outside the job and delivered rows unchanged', :aggregate_failures do
      pending_row = delete_row
      other_row = delete_row
      delivered_row = delete_row(l0_delivered_at: 1.day.ago)

      expect { worker.perform(entity_type, [pending_row.id, delivered_row.id]) }
        .not_to change { delivered_row.reload.attributes }

      expect(replicator).to have_received(:bulk_deliver).with([pending_row])
      expect(other_row.reload.l0_delivered_at).to be_nil
    end

    context 'when no row of the job is pending' do
      def expect_no_delivery
        expect(Authn::IamReplication::OauthAccessTokenReplicator).not_to receive(:new)
        expect(::Gitlab::AuthLogger).not_to receive(:info)
      end

      it 'does nothing for an id with no row' do
        expect_no_delivery

        worker.perform(entity_type, [non_existing_record_id])
      end

      it 'does nothing for a delivered row' do
        delivered_row = delete_row(l0_delivered_at: 1.day.ago)
        expect_no_delivery

        worker.perform(entity_type, [delivered_row.id])
      end
    end

    it 'logs one line with the row count and the result, and no ids' do
      allow(::Gitlab::AuthLogger).to receive(:info)

      worker.perform(entity_type, [delete_row.id, delete_row.id])

      expect(::Gitlab::AuthLogger).to have_received(:info).once.with({
        Labkit::Fields::CLASS_NAME => described_class.name,
        'message' => 'IAM outbox batch delivery', 'layer' => 3, 'entity_type' => entity_type,
        'event_type' => 'delete', 'target' => Authn::IamReplication::DrainWorker::TARGET,
        'rows' => 2, 'result' => :delivered
      })
    end

    context 'when the replicator raises a RequestError' do
      before do
        allow(replicator).to receive(:bulk_deliver)
          .and_raise(Authn::IamService::GrpcClient::RequestError.new('down', reason: :unavailable))
      end

      it 'changes no row, logs the reason as error_type and raises' do
        row = delete_row
        expect(::Gitlab::AuthLogger).to receive(:info)
          .with(hash_including('result' => :error, 'error_type' => 'unavailable', 'rows' => 1))

        expect { worker.perform(entity_type, [row.id]) }
          .to raise_error(Authn::IamService::GrpcClient::RequestError)
          .and not_change { row.reload.attributes }
      end
    end

    context 'with an unknown entity type' do
      it 'logs the entity type of the job and raises' do
        row = delete_row
        expect(::Gitlab::AuthLogger).to receive(:info)
          .with(hash_including('entity_type' => 'unknown', 'error_type' => 'ArgumentError'))

        expect { worker.perform('unknown', [row.id]) }.to raise_error(ArgumentError, /unknown entity_type/)
      end
    end

    it 'runs one SELECT and one UPDATE on iam_outbox for three rows' do
      ids = Array.new(3) { |i| delete_row(source_id: i + 1).id }

      recorder = ActiveRecord::QueryRecorder.new { worker.perform(entity_type, ids) }

      expect(recorder.log.grep(/"iam_outbox"/).size).to eq(2)
    end

    context 'when the iam_data_replication feature flag is disabled' do
      before do
        stub_feature_flags(iam_data_replication: false)
      end

      it 'is a no-op and never builds a replicator' do
        row = delete_row
        expect(Authn::IamReplication::OauthAccessTokenReplicator).not_to receive(:new)

        expect { worker.perform(entity_type, [row.id]) }.not_to change { row.reload.l0_delivered_at }
      end
    end

    context 'when the IAM auth service is disabled' do
      before do
        allow(::Authn::IamAuthService).to receive(:enabled?).and_return(false)
      end

      it 'is a no-op and never builds a replicator' do
        row = delete_row
        expect(Authn::IamReplication::OauthAccessTokenReplicator).not_to receive(:new)

        expect { worker.perform(entity_type, [row.id]) }.not_to change { row.reload.l0_delivered_at }
      end
    end

    context 'with the real replicator' do
      let(:client) { instance_double(Authn::IamService::GrpcClient, bulk_delete_oauth_refresh_tokens: nil) }

      before do
        allow(Authn::IamReplication::OauthAccessTokenReplicator).to receive(:new).and_call_original
        allow(Authn::IamService::GrpcClient).to receive(:new).and_return(client)
      end

      it 'sends each token id once in one call and marks every row delivered', :aggregate_failures do
        rows = [delete_row(source_id: 5), delete_row(source_id: 5), delete_row(source_id: 6)]

        worker.perform(entity_type, rows.map(&:id))

        expect(client).to have_received(:bulk_delete_oauth_refresh_tokens).once.with(
          token_ids: match_array([{ owning_cell_id: 1, source_id: 5 }, { owning_cell_id: 1, source_id: 6 }])
        )
        expect(Authn::IamOutbox.id_in(rows).l0_undelivered).to be_empty
      end
    end
  end
end
