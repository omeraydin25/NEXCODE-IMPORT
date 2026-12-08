# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::AuditScope, feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }

  def policy(namespace_id:)
    Govern::PolicyEngine::DecidedPolicy.new(id: 1, organization_id: 1, name: 'Baseline', mode: 'enforce',
      version: 1, namespace_id: namespace_id, trigger_type: 'project.after_create')
  end

  describe '.for' do
    it 'is the namespace that authored the policy' do
      expect(described_class.for(policy(namespace_id: group.id))).to eq(group)
    end

    it 'is the instance for an organization-wide policy' do
      expect(described_class.for(policy(namespace_id: nil))).to be_an_instance_of(::Gitlab::Audit::InstanceScope)
    end

    it 'is the instance when the namespace no longer exists' do
      expect(described_class.for(policy(namespace_id: non_existing_record_id)))
        .to be_an_instance_of(::Gitlab::Audit::InstanceScope)
    end
  end
end
