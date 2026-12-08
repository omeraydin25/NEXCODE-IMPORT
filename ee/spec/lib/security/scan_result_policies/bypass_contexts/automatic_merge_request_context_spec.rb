# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::BypassContexts::AutomaticMergeRequestContext, feature_category: :security_policy_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }
  let_it_be(:security_policy) { create(:security_policy, linked_projects: [project]) }
  let(:reason) { 'Automatically bypassed' }

  subject(:context) { described_class.new(merge_request: merge_request, reason: reason) }

  describe '#audit_name' do
    it 'returns the automatic merge request bypass name regardless of type' do
      expect(context.audit_name(:service_account)).to eq('security_policy_merge_request_automatic_bypass')
      expect(context.audit_name(:access_token)).to eq('security_policy_merge_request_automatic_bypass')
    end
  end

  describe '#audit_message' do
    using RSpec::Parameterized::TableSyntax

    where(:bypass_type, :actor_description) do
      :service_account | 'service account'
      :access_token    | 'access token'
    end

    with_them do
      it 'describes the bot that automatically bypassed the policy' do
        message = context.audit_message(bypass_type: bypass_type, identifier: nil,
          branch_name: 'main', project: project, user: user, security_policy: security_policy)

        expect(message).to eq(
          "Security policy #{security_policy.name} in merge request " \
            "(#{project.full_path}!#{merge_request.iid}) has been automatically bypassed by " \
            "#{actor_description} #{user.name}"
        )
      end
    end
  end

  describe '#enrich_audit_details' do
    it 'adds merge request details and preserves the bypass_type' do
      details = { bypass_type: :service_account, service_account_id: user.id }

      expect(context.enrich_audit_details(details, project: project, user: user)).to eq(
        bypass_type: :service_account,
        service_account_id: user.id,
        merge_request_id: merge_request.id,
        merge_request_iid: merge_request.iid,
        reason: reason
      )
    end
  end

  describe '#bypass_reason' do
    it 'returns the reason' do
      expect(context.bypass_reason).to eq(reason)
    end
  end
end
