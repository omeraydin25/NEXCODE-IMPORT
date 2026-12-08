# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::BypassContexts::DependencyFirewallContext, feature_category: :dependency_firewall do
  subject(:context) { described_class.new(purl: purl, operation: 'package download', session_id: session_id) }

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:security_policy) { create(:security_policy, :dependency_firewall_policy, name: 'Block policy') }

  let(:purl) { 'pkg:npm/lodash@4.17.21' }
  let(:session_id) { nil }

  describe '#audit_name' do
    it 'returns the bypass type specific dependency firewall name', :aggregate_failures do
      expect(context.audit_name(:access_token)).to eq('dependency_firewall_access_token_bypass')
      expect(context.audit_name(:user)).to eq('dependency_firewall_user_bypass')
    end
  end

  describe '#audit_message' do
    it 'names the policy, project, bypass actor, operation, and package' do
      message = context.audit_message(bypass_type: :access_token, identifier: [123], branch_name: nil,
        project: project, user: user, security_policy: security_policy)

      expect(message).to eq(
        "Dependency firewall policy 'Block policy' for project '#{project.full_path}' " \
          "has been bypassed by access_token with ID: [123] for package download of #{purl}"
      )
    end
  end

  describe '#enrich_audit_details' do
    it 'adds the package and operation' do
      expect(context.enrich_audit_details({ bypass_type: :user })).to eq(
        bypass_type: :user, purl: purl, operation: 'package download'
      )
    end

    context 'with a session id' do
      let(:session_id) { 'session-1' }

      it 'adds the session id' do
        expect(context.enrich_audit_details({})).to include(session_id: 'session-1')
      end
    end
  end

  describe '#bypass_reason' do
    it 'returns nil because package requests carry no bypass reason' do
      expect(context.bypass_reason).to be_nil
    end
  end
end
