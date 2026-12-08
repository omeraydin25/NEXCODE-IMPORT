# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ExternalAgents::ServiceAccountFinder, feature_category: :ai_governance do
  let_it_be_with_reload(:root_group) { create(:group) }
  let_it_be_with_reload(:service_account) do
    create(:service_account, composite_identity_enforced: true, provisioned_by_group: root_group)
  end

  let(:group) { root_group }
  let(:agent_type) { 'claude-code' }

  subject(:found) { described_class.new(root_group: group, agent_type: agent_type).service_account }

  # @note Writes the column directly: the model validation is covered in the Ai::NamespaceSetting spec, and
  #   these examples need values that validation would refuse.
  def configure(namespace, account)
    settings = namespace.ai_settings || namespace.build_ai_settings
    settings.save! unless settings.persisted?
    settings.update_column(:external_agent_service_account_id, account&.id)
  end

  context 'when the root group configured the service account' do
    before do
      configure(root_group, service_account)
    end

    it 'returns it' do
      expect(found).to eq(service_account)
    end

    describe '#execute' do
      it 'returns the account as a relation' do
        expect(described_class.new(root_group: group, agent_type: agent_type).execute)
          .to contain_exactly(service_account)
      end
    end

    context 'when the account no longer enforces composite identity' do
      before do
        service_account.update!(composite_identity_enforced: false)
      end

      it { is_expected.to be_nil }
    end

    context 'when the account is blocked' do
      before do
        service_account.block!
      end

      it { is_expected.to be_nil }
    end

    context 'when the account is now provisioned by another group' do
      before do
        service_account.user_detail.update!(provisioned_by_group: create(:group))
      end

      it { is_expected.to be_nil }
    end

    context 'when the agent type is not supported' do
      let(:agent_type) { 'opencode' }

      it { is_expected.to be_nil }
    end

    context 'when an AI Catalog flow later acts as the account' do
      before do
        create(:ai_catalog_item_consumer, :for_flow, group: root_group, project: nil, service_account: service_account)
      end

      it { is_expected.to be_nil }
    end

    context 'when a flow trigger later acts as the account' do
      before do
        create(:ai_flow_trigger, project: create(:project, group: root_group), user: service_account)
      end

      it { is_expected.to be_nil }
    end

    context 'when a Duo Agent Platform workflow later ran as the account' do
      before do
        create(:duo_workflows_workflow, project: create(:project, group: root_group), service_account: service_account)
      end

      it { is_expected.to be_nil }
    end
  end

  context 'when the root group configured no service account' do
    # service_account qualifies in every other respect, so this fails if the finder infers an account.
    it { is_expected.to be_nil }

    it 'does not query users' do
      recorder = ActiveRecord::QueryRecorder.new { found }

      expect(recorder.log).not_to include(a_string_matching(/FROM "users"/))
    end
  end

  context 'when the configured account is a human user' do
    before do
      configure(root_group, create(:user))
    end

    it { is_expected.to be_nil }
  end

  context 'when the group is not a root group' do
    let(:group) { create(:group, parent: root_group) }

    before do
      configure(group, create(:service_account, composite_identity_enforced: true, provisioned_by_group: group))
    end

    it { is_expected.to be_nil }
  end
end
