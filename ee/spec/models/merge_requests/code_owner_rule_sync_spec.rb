# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::CodeOwnerRuleSync, feature_category: :code_review_workflow do
  let_it_be(:merge_request) { create(:merge_request) }

  describe 'associations' do
    it { is_expected.to belong_to(:merge_request).required }
  end

  describe 'sharding key' do
    it 'is populated from the target project' do
      rule_sync = described_class.create!(merge_request: merge_request)

      expect(rule_sync.project_id).to eq(merge_request.target_project_id)
    end
  end

  describe '.for_project' do
    it 'returns the rows of the given project' do
      rule_sync = create(:merge_requests_code_owner_rule_sync, merge_request: merge_request)
      create(:merge_requests_code_owner_rule_sync)

      expect(described_class.for_project(merge_request.target_project_id)).to contain_exactly(rule_sync)
    end
  end

  describe '.enabled_for?' do
    subject { described_class.enabled_for?(merge_request.target_project) }

    before do
      stub_licensed_features(code_owners: true)
    end

    it { is_expected.to be(true) }

    context 'when code owners are not licensed' do
      before do
        stub_licensed_features(code_owners: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when record_code_owner_rule_syncs is disabled' do
      before do
        stub_feature_flags(record_code_owner_rule_syncs: false)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '.lock_for!' do
    it 'creates a pending row when there is none' do
      rule_sync = described_class.lock_for!(merge_request)

      expect(rule_sync).to have_attributes(
        merge_request_id: merge_request.id,
        project_id: merge_request.target_project_id,
        merge_request_diff_id: nil
      )
    end

    it 'returns the existing row unchanged' do
      existing = create(:merge_requests_code_owner_rule_sync, merge_request: merge_request,
        merge_request_diff_id: 10)

      expect(described_class.lock_for!(merge_request)).to eq(existing)
      expect(existing.reload.merge_request_diff_id).to eq(10)
    end

    it 'returns nil when the row is deleted between the insert and the lock' do
      allow(described_class).to receive(:insert).and_wrap_original do |original, *args|
        original.call(*args)
        described_class.where(merge_request_id: merge_request.id).delete_all
      end

      expect(described_class.lock_for!(merge_request)).to be_nil
    end
  end

  describe '.record' do
    let(:diff_id) { merge_request.merge_request_diff.id }
    let(:rule_sync) { described_class.find(merge_request.id) }
    let(:session) { Gitlab::Database::LoadBalancing::SessionMap.current(described_class.load_balancer) }

    def record_from_replica(rules_written)
      Gitlab::Database::LoadBalancing::SessionMap.clear_session

      described_class.record(merge_request, diff_id) { rules_written }
    end

    after do
      Gitlab::Database::LoadBalancing::SessionMap.clear_session
    end

    it 'records the diff on the first sync' do
      record_from_replica(false)

      expect(rule_sync.merge_request_diff_id).to eq(diff_id)
    end

    it 'yields with reads on the primary' do
      on_primary = nil

      Gitlab::Database::LoadBalancing::SessionMap.clear_session
      described_class.record(merge_request, diff_id) { on_primary = session.use_primary? }

      expect(on_primary).to be(true)
    end

    context 'when the row records an older diff' do
      before do
        create(:merge_requests_code_owner_rule_sync, merge_request: merge_request, merge_request_diff_id: diff_id - 1)
      end

      it 'records the diff without moving the session to the primary', :aggregate_failures do
        record_from_replica(false)

        expect(rule_sync.merge_request_diff_id).to eq(diff_id)
        expect(session.use_primary?).to be(false)
      end
    end

    context 'when the row records the diff' do
      before do
        create(:merge_requests_code_owner_rule_sync, :synced, merge_request: merge_request, updated_at: 1.day.ago)
      end

      it 'leaves the row alone when no rule is written', :aggregate_failures do
        expect { record_from_replica(false) }.not_to change { rule_sync.reload.updated_at }

        expect(session.use_primary?).to be(false)
      end

      it 'updates the row and moves the session to the primary when a rule is written', :aggregate_failures do
        expect { record_from_replica(true) }.to change { rule_sync.reload.updated_at }

        expect(session.use_primary?).to be(true)
      end

      context 'when the session is already on the primary' do
        it 'keeps it there' do
          Gitlab::Database::LoadBalancing::SessionMap.clear_session
          session.use_primary!

          described_class.record(merge_request, diff_id) { false }

          expect(session.use_primary?).to be(true)
        end
      end
    end

    context 'when the row records a newer diff' do
      before do
        create(:merge_requests_code_owner_rule_sync, merge_request: merge_request, merge_request_diff_id: diff_id + 1)
      end

      it 'does not yield' do
        expect { |block| described_class.record(merge_request, diff_id, &block) }.not_to yield_control
      end
    end
  end

  describe '.delete_for' do
    let(:log_message) { 'Deleted code owner rule sync' }

    before do
      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
    end

    context 'when the merge request has a row' do
      let!(:rule_sync) { create(:merge_requests_code_owner_rule_sync, :synced, merge_request: merge_request) }

      it 'deletes it and logs when the rules were last synced' do
        expect(Gitlab::AppJsonLogger).to receive(:info).with(
          hash_including(
            message: log_message,
            merge_request_id: merge_request.id,
            merge_request_state: merge_request.state,
            merge_request_diff_id: rule_sync.merge_request_diff_id,
            code_owner_rules_synced_at: rule_sync.reload.updated_at.iso8601
          )
        )

        expect { described_class.delete_for(merge_request) }
          .to change { described_class.exists?(merge_request.id) }.to(false)
      end

      context 'when record_code_owner_rule_syncs is disabled' do
        before do
          stub_feature_flags(record_code_owner_rule_syncs: false)
        end

        it 'keeps it' do
          expect { described_class.delete_for(merge_request) }
            .not_to change { described_class.exists?(merge_request.id) }
        end
      end
    end

    context 'when the merge request has no row' do
      it 'does not log' do
        expect(Gitlab::AppJsonLogger).not_to receive(:info).with(hash_including(message: log_message))

        described_class.delete_for(merge_request)
      end
    end
  end

  describe '#ahead_of?' do
    it 'is only true for a recorded diff newer than the given one' do
      expect(described_class.new(merge_request_diff_id: nil).ahead_of?(5)).to be(false)
      expect(described_class.new(merge_request_diff_id: 5).ahead_of?(5)).to be(false)
      expect(described_class.new(merge_request_diff_id: 6).ahead_of?(5)).to be(true)
    end
  end
end
