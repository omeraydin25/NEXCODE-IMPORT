# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::UnreachableFallback, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }

  subject(:unreachable_fallback) { described_class.new(project) }

  describe '#fallback' do
    it 'blocks when no policy applies, keeping the outage behavior until gitlab-org&24808' do
      expect(unreachable_fallback.fallback).to eq('block')
    end

    it 'blocks for an enforced policy, none of which sets fallback_behavior until gitlab-org&24808' do
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project])

      expect(unreachable_fallback.fallback).to eq('block')
    end

    it 'warns when every policy is warn-only' do
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project], enforcement_type: 'warn')
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project], enforcement_type: 'warn')

      expect(unreachable_fallback.fallback).to eq('warn')
    end

    it 'blocks when a warn-only and an enforced policy both apply, since the strictest wins' do
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project], enforcement_type: 'warn')
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project])

      expect(unreachable_fallback.fallback).to eq('block')
    end

    it 'ignores a disabled enforced policy' do
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project], enforcement_type: 'warn')
      create(:security_policy, :dependency_firewall_policy, linked_projects: [project], enabled: false)

      expect(unreachable_fallback.fallback).to eq('warn')
    end
  end
end
