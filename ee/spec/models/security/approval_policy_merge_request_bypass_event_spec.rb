# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ApprovalPolicyMergeRequestBypassEvent, feature_category: :security_policy_management do
  describe 'associations' do
    it { is_expected.to belong_to(:project) }
    it { is_expected.to belong_to(:security_policy) }
    it { is_expected.to belong_to(:user).optional }
    it { is_expected.to belong_to(:merge_request) }
    it { is_expected.to belong_to(:merge_request_diff).optional }
  end

  describe 'validations' do
    subject { build(:approval_policy_merge_request_bypass_event, security_policy: create(:security_policy)) }

    it { is_expected.to validate_presence_of(:reason) }
    it { is_expected.to validate_length_of(:reason).is_at_most(1024) }
    it { is_expected.to validate_uniqueness_of(:project_id).scoped_to([:merge_request_id, :security_policy_id]) }
  end

  describe 'scopes' do
    describe '.automatic' do
      let_it_be(:merge_request) { create(:merge_request) }
      let_it_be(:project) { merge_request.project }

      let_it_be(:automatic_event) do
        create(:approval_policy_merge_request_bypass_event,
          project: project, merge_request: merge_request, merge_request_diff: merge_request.merge_request_diff)
      end

      let_it_be(:manual_event) do
        create(:approval_policy_merge_request_bypass_event, project: project, merge_request: merge_request)
      end

      it 'returns only events recorded against a merge request diff' do
        expect(described_class.automatic).to contain_exactly(automatic_event)
      end
    end

    describe '.for_security_policies' do
      let_it_be(:event) { create(:approval_policy_merge_request_bypass_event) }
      let_it_be(:other_event) { create(:approval_policy_merge_request_bypass_event) }

      it 'returns the events of the given policies' do
        expect(described_class.for_security_policies([event.security_policy_id])).to contain_exactly(event)
      end
    end

    describe '.not_for_merge_request_diff' do
      let_it_be(:merge_request) { create(:merge_request) }
      let_it_be(:project) { merge_request.project }
      let_it_be(:older_diff) { merge_request.merge_request_diff }
      let_it_be(:latest_diff) { create(:merge_request_diff, merge_request: merge_request) }

      let_it_be(:older_event) do
        create(:approval_policy_merge_request_bypass_event,
          project: project, merge_request: merge_request, merge_request_diff: older_diff)
      end

      let_it_be(:latest_event) do
        create(:approval_policy_merge_request_bypass_event,
          project: project, merge_request: merge_request, merge_request_diff: latest_diff)
      end

      it 'returns the automatic events recorded against another merge request diff' do
        expect(described_class.automatic.not_for_merge_request_diff(latest_diff.id)).to contain_exactly(older_event)
      end
    end
  end

  describe '.pluck_policy_and_diff_ids' do
    let_it_be(:merge_request) { create(:merge_request) }
    let_it_be(:project) { merge_request.project }

    let_it_be(:automatic_event) do
      create(:approval_policy_merge_request_bypass_event,
        project: project, merge_request: merge_request, merge_request_diff: merge_request.merge_request_diff)
    end

    let_it_be(:manual_event) do
      create(:approval_policy_merge_request_bypass_event, project: project, merge_request: merge_request)
    end

    it 'returns the security policy and merge request diff IDs of each event' do
      expect(described_class.pluck_policy_and_diff_ids).to contain_exactly(
        [automatic_event.security_policy_id, merge_request.merge_request_diff.id],
        [manual_event.security_policy_id, nil]
      )
    end
  end

  describe '#automatic?' do
    let(:merge_request_diff) { build_stubbed(:merge_request_diff) }

    it 'is true when the bypass is recorded against a merge request diff' do
      event = build_stubbed(:approval_policy_merge_request_bypass_event, merge_request_diff: merge_request_diff)

      expect(event).to be_automatic
    end

    it 'is false when the bypass has no merge request diff' do
      event = build_stubbed(:approval_policy_merge_request_bypass_event, merge_request_diff: nil)

      expect(event).not_to be_automatic
    end
  end

  describe '#applies_to?' do
    let(:merge_request) { build_stubbed(:merge_request, latest_merge_request_diff_id: 2) }

    subject(:event) { build_stubbed(:approval_policy_merge_request_bypass_event, merge_request_diff_id: diff_id) }

    context 'with a manual bypass' do
      let(:diff_id) { nil }

      it { is_expected.to be_applies_to(merge_request) }
    end

    context 'with an automatic bypass for the latest diff' do
      let(:diff_id) { 2 }

      it { is_expected.to be_applies_to(merge_request) }
    end

    context 'with an automatic bypass for an older diff' do
      let(:diff_id) { 1 }

      it { is_expected.not_to be_applies_to(merge_request) }
    end
  end

  context 'with loose foreign key on approval_policy_merge_request_bypass_events.merge_request_diff_id' do
    it_behaves_like 'cleanup by a loose foreign key', on_delete: :async_nullify do
      let_it_be(:parent) { create(:merge_request_diff) }
      let_it_be(:model) { create(:approval_policy_merge_request_bypass_event, merge_request_diff: parent) }
    end
  end
end
