# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::MergeRequestEvaluationLease, :clean_gitlab_redis_shared_state, feature_category: :security_policy_management do
  let(:merge_request_id) { non_existing_record_id }
  let(:key) { "security_policy_mr_evaluation:sync_any_merge_request_rules:#{merge_request_id}" }

  describe '.with_lease' do
    it 'yields under the lease, releases it and returns true', :aggregate_failures do
      held_during_block = nil

      result = described_class.with_lease(:sync_any_merge_request_rules, merge_request_id) do
        held_during_block = Gitlab::ExclusiveLease.new(key, timeout: 1.minute).exists?
      end

      expect(result).to be(true)
      expect(held_during_block).to be(true)
      expect(Gitlab::ExclusiveLease.new(key, timeout: 1.minute).exists?).to be(false)
    end

    it 'releases the lease when the block raises' do
      expect do
        described_class.with_lease(:sync_any_merge_request_rules, merge_request_id) { raise ArgumentError }
      end.to raise_error(ArgumentError)

      expect(Gitlab::ExclusiveLease.new(key, timeout: 1.minute).exists?).to be(false)
    end

    context 'when another job holds the lease' do
      before do
        Gitlab::ExclusiveLease.new(key, timeout: 1.minute).try_obtain
      end

      it 'returns false without yielding' do
        expect { |block| described_class.with_lease(:sync_any_merge_request_rules, merge_request_id, &block) }
          .not_to yield_control

        expect(described_class.with_lease(:sync_any_merge_request_rules, merge_request_id) { nil }).to be(false)
      end

      it 'does not block other steps or other merge requests', :aggregate_failures do
        expect(described_class.with_lease(:sync_preexisting_states, merge_request_id) { nil }).to be(true)
        expect(described_class.with_lease(:sync_any_merge_request_rules, merge_request_id + 1) { nil }).to be(true)
      end
    end
  end
end
