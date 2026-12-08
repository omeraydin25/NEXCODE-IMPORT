# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::UpdateSecurityPoliciesService, feature_category: :security_policy_management do
  let(:service) { described_class.new(policies_changes: policies_changes) }

  let_it_be_with_reload(:db_policy) do
    create(:security_policy, name: 'Policy', description: 'description')
  end

  let_it_be(:rule_content_1) do
    {
      type: 'scan_finding',
      branches: [],
      scanners: %w[container_scanning],
      vulnerabilities_allowed: 0,
      severity_levels: %w[critical],
      vulnerability_states: %w[detected]
    }
  end

  let_it_be(:rule_content_2) do
    {
      type: 'scan_finding',
      branches: [],
      scanners: %w[dependency_scanning],
      vulnerabilities_allowed: 0,
      severity_levels: %w[critical],
      vulnerability_states: %w[detected]
    }
  end

  let_it_be(:rule_content_3) do
    {
      type: 'license_finding',
      branches: [],
      match_on_inclusion_license: true,
      license_types: %w[BSD MIT],
      license_states: %w[newly_detected detected]
    }
  end

  let(:yaml_policy) do
    {
      name: 'Policy',
      description: 'description',
      rules: [rule_content_1, rule_content_2]
    }
  end

  let_it_be(:approval_policy_rule_1) do
    create(:approval_policy_rule, :scan_finding, rule_index: 1, security_policy: db_policy, content: rule_content_1)
  end

  let_it_be(:approval_policy_rule_2) do
    create(:approval_policy_rule, :scan_finding, rule_index: 2, security_policy: db_policy, content: rule_content_2)
  end

  let(:policies_changes) do
    [Security::SecurityOrchestrationPolicies::PolicyComparer.new(
      db_policy: db_policy,
      yaml_policy: yaml_policy,
      policy_index: 0
    )]
  end

  describe '#execute' do
    shared_examples 'returning the policies array' do
      it 'returns the policies array' do
        expect(service.execute).to eq([db_policy])
      end
    end

    context 'when there are no policy changes' do
      it_behaves_like 'returning the policies array'

      it 'does not update any policies' do
        expect { service.execute }.to not_change { db_policy.name }
          .and not_change { db_policy.description }
          .and not_change { db_policy.rules.count }.from(2)
      end
    end

    context 'when there are policy changes and created rules' do
      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          description: 'Updated description',
          rules: [rule_content_1, rule_content_2, rule_content_3]
        }
      end

      it_behaves_like 'returning the policies array'

      it 'updates policy attributes and rules' do
        expect { service.execute }.to change { db_policy.name }.to('Updated Policy')
          .and change { db_policy.description }.to('Updated description')
          .and change { db_policy.rules.count }.from(2).to(3)
      end

      it 'sets the id in rules_diff for created rules' do
        service.execute

        created_rule = Security::ApprovalPolicyRule.last
        created_rule_diff = policies_changes.first.diff.rules_diff.created.first

        expect(created_rule_diff.id).to eq(created_rule.id)
      end
    end

    context 'when there are deleted rules' do
      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          description: 'Updated description',
          rules: [rule_content_2]
        }
      end

      it_behaves_like 'returning the policies array'

      it 'sets the deleted rules to be deleted' do
        expect { service.execute }.to change { Security::ApprovalPolicyRule.last.rule_index }.from(2).to(-3)
          .and change {
                 Security::ApprovalPolicyRule.first.typed_content.deep_symbolize_keys
               }.from(rule_content_1).to(rule_content_2)
      end
    end

    context 'when all rules are deleted' do
      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          description: 'Updated description',
          rules: []
        }
      end

      it_behaves_like 'returning the policies array'

      it 'sets the rule_index to negative values' do
        service.execute

        expect(approval_policy_rule_1.reload.rule_index).to eq(-3)
        expect(approval_policy_rule_2.reload.rule_index).to eq(-4)
      end
    end

    context 'when a rule from an earlier deletion still occupies the next negative index' do
      let_it_be(:orphaned_rule) do
        create(:approval_policy_rule, :scan_finding, rule_index: -2, security_policy: db_policy,
          content: rule_content_1)
      end

      let(:yaml_policy) do
        {
          name: 'Policy',
          description: 'description',
          rules: [rule_content_1]
        }
      end

      it 'assigns an index beyond the existing one instead of colliding with it' do
        expect { service.execute }.not_to raise_error

        expect(approval_policy_rule_2.reload.rule_index).to eq(-3)
        expect(orphaned_rule.reload.rule_index).to eq(-2)
      end
    end

    context 'when the policy has no rules' do
      let_it_be_with_reload(:db_policy) { create(:security_policy, name: 'Policy', description: 'description') }

      let(:yaml_policy) do
        {
          name: 'Policy',
          description: 'description',
          rules: [rule_content_1]
        }
      end

      it 'creates the rule at index 0' do
        expect { service.execute }.to change { db_policy.rules.count }.from(0).to(1)

        expect(db_policy.rules.first.rule_index).to eq(0)
      end
    end

    context 'when there are updated rules' do
      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          description: 'Updated description',
          rules: [rule_content_1, rule_content_3]
        }
      end

      it_behaves_like 'returning the policies array'

      it 'updates the existing rules' do
        expect { service.execute }.to change {
                                        Security::ApprovalPolicyRule.last.typed_content.deep_symbolize_keys
                                      }.to(rule_content_3)
      end
    end

    context 'when there are updated and created rules' do
      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          description: 'Updated description',
          rules: [rule_content_1, rule_content_3, rule_content_2]
        }
      end

      it_behaves_like 'returning the policies array'

      it 'updates the existing rule and creates a new rule' do
        service.execute

        last_rule = Security::ApprovalPolicyRule.last
        expect(last_rule.typed_content.deep_symbolize_keys).to eq(rule_content_2)
        expect(last_rule.rule_index).to eq(3)
        expect(approval_policy_rule_2.reload.typed_content.deep_symbolize_keys).to eq(rule_content_3)
      end
    end

    context 'when the content of pipeline execution policy gets updated' do
      let_it_be(:old_config_project) { create(:project, :empty_repo) }
      let_it_be(:new_config_project) { create(:project, :empty_repo) }
      let_it_be_with_reload(:db_policy) do
        create(:security_policy, :pipeline_execution_policy, name: 'Policy',
          content: {
            pipeline_config_strategy: 'inject_ci',
            content: { include: [{ project: old_config_project.full_path, file: 'file.yml' }] }
          })
      end

      let(:yaml_policy) do
        {
          name: 'Updated Policy',
          content: { include: [{ project: new_config_project.full_path, file: 'file.yml' }] }
        }
      end

      before do
        db_policy.update_pipeline_execution_policy_config_link!
      end

      it_behaves_like 'returning the policies array'

      context 'when project in the content gets updated' do
        it 'updates the policy config links' do
          expect { service.execute }.to change { db_policy.reload.security_pipeline_execution_policy_config_link }
          expect(db_policy.security_pipeline_execution_policy_config_link.project).to eq(new_config_project)
        end
      end

      context 'when file in the content gets updated' do
        let(:yaml_policy) do
          {
            name: 'Updated Policy',
            content: { include: [{ project: old_config_project.full_path, file: 'new_file.yml' }] }
          }
        end

        it_behaves_like 'returning the policies array'

        it 'does not update the policy config links' do
          expect { service.execute }.not_to change { db_policy.reload.security_pipeline_execution_policy_config_link }
        end
      end

      context 'when ref in the content gets updated' do
        let(:yaml_policy) do
          {
            name: 'Updated Policy',
            content: { include: [{ project: old_config_project.full_path, file: 'file.yml', ref: 'develop' }] }
          }
        end

        it_behaves_like 'returning the policies array'

        it 'does not update the policy config links' do
          expect { service.execute }.not_to change { db_policy.reload.security_pipeline_execution_policy_config_link }
        end
      end
    end

    context 'when a dependency firewall policy gains an age rule' do
      let_it_be(:license_rule_content) { { type: 'license', denied: [{ name: 'MIT License' }] } }

      let_it_be_with_reload(:db_policy) do
        create(:security_policy, :dependency_firewall_policy, name: 'DFW Policy', description: 'dfw description')
      end

      let_it_be(:dfw_license_rule) do
        create(:dependency_firewall_policy_rule, rule_index: 1, security_policy: db_policy,
          content: license_rule_content.except(:type))
      end

      let(:yaml_policy) do
        {
          name: 'DFW Policy',
          description: 'dfw description',
          enabled: true,
          enforcement_type: 'enforced',
          rules: [license_rule_content, { type: 'age', age_unknown: 'warn', denied: [{ newer_than: 7 }] }]
        }
      end

      it_behaves_like 'returning the policies array'

      it 'persists both rules' do
        expect { service.execute }.not_to raise_error
        expect(db_policy.dependency_firewall_policy_rules.reload.pluck(:type)).to contain_exactly('license', 'age')
      end

      context 'when dependency_firewall_age_rule is disabled' do
        before do
          stub_feature_flags(dependency_firewall_age_rule: false)
        end

        it 'persists the license rule and does not raise for the unsupported age rule' do
          expect { service.execute }.not_to raise_error
          expect(db_policy.dependency_firewall_policy_rules.reload.pluck(:type)).to contain_exactly('license')
        end
      end
    end

    context 'when a skipped rule precedes a stored rule' do
      let_it_be(:package_version_rule_content) do
        { type: 'package_version', denied: [{ name: 'lodash', version: '4.17.20' }] }
      end

      let_it_be_with_reload(:db_policy) do
        create(:security_policy, :dependency_firewall_policy, name: 'DFW Policy', description: 'dfw description')
      end

      let_it_be(:dfw_license_rule) do
        create(:dependency_firewall_policy_rule, rule_index: 1, security_policy: db_policy,
          content: { denied: [{ name: 'MIT License' }] })
      end

      let(:rules) { [package_version_rule_content] }
      let(:yaml_policy) do
        {
          name: 'DFW Policy',
          description: 'dfw description',
          enabled: true,
          enforcement_type: 'enforced',
          rules: rules
        }
      end

      before do
        stub_feature_flags(dependency_firewall_package_version: false)
      end

      context 'when the stored rule is removed from the policy' do
        it 'deletes the stored rule', :aggregate_failures do
          service.execute

          expect(db_policy.dependency_firewall_policy_rules.reload.undeleted).to be_empty
          expect(dfw_license_rule.reload.rule_index).to be_negative
        end
      end

      context 'when a rule stored while the flag was on is now skipped' do
        let(:rules) { [{ type: 'license', denied: [{ name: 'MIT License' }] }] }

        before do
          create(:dependency_firewall_policy_rule, rule_index: 0, security_policy: db_policy,
            type: Security::DependencyFirewallPolicyRule.types[:package_version],
            content: package_version_rule_content.except(:type))
        end

        it 'leaves the stored rules untouched', :aggregate_failures do
          service.execute

          expect(db_policy.dependency_firewall_policy_rules.reload.undeleted.count).to eq(2)
          expect(dfw_license_rule.reload.rule_index).to eq(1)
        end
      end

      context 'when the stored rule is edited' do
        let(:rules) do
          [package_version_rule_content, { type: 'license', denied: [{ name: 'GPL-3.0' }] }]
        end

        it 'updates the stored rule in place', :aggregate_failures do
          service.execute

          stored_rules = db_policy.dependency_firewall_policy_rules.reload.undeleted
          expect(stored_rules.map(&:id)).to contain_exactly(dfw_license_rule.id)
          expect(stored_rules.first.typed_content.deep_symbolize_keys).to include(denied: [{ name: 'GPL-3.0' }])
        end
      end
    end
  end
end
