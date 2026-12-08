# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::PolicyEvaluator, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:policy_config) { create(:security_orchestration_policy_configuration, project: project) }

  let(:name) { 'lodash' }
  let(:purl_type) { 'npm' }
  let(:version) { '4.17.21' }
  let(:licenses) { ['MIT'] }
  let(:malicious_packages) { [] }

  let(:denied_mit_rule) { { type: 'license', denied: [{ name: 'MIT' }] } }
  let(:allowed_mit_rule) { { type: 'license', allowed: [{ name: 'MIT' }] } }
  let(:denied_malicious_rule) { { type: 'malicious', denied: [{ is_malicious: true }] } }

  subject(:result) do
    described_class.new(project, user).evaluate(name,
      purl_type: purl_type, version: version, licenses: licenses, malicious_packages: malicious_packages)
  end

  before do
    stub_feature_flags(dependency_firewall_access: true)
  end

  # Creates a valid Security::Policy record for the dependency_firewall_policy type and links it
  # to the project via security_policy_project_links so project.security_policies finds it.
  # policy_index must be unique per (policy_config, type) within a single test example.
  def create_firewall_policy(
    name:, rules:, bypass_settings: { users: [], access_tokens: [] },
    enforcement_type: 'enforced', policy_index: 0)
    policy = create(:security_policy, :dependency_firewall_policy,
      security_orchestration_policy_configuration: policy_config,
      name: name,
      policy_index: policy_index,
      linked_projects: [project],
      content: {
        name: name,
        enabled: true,
        enforcement_type: enforcement_type,
        rules: rules,
        bypass_settings: bypass_settings
      })

    Array.wrap(policy.content&.deep_symbolize_keys&.dig(:rules)).each_with_index do |rule_hash, index|
      create(:dependency_firewall_policy_rule,
        security_policy: policy,
        rule_index: index,
        type: Security::DependencyFirewallPolicyRule.types[rule_hash[:type]],
        content: rule_hash.except(:type))
    end

    policy
  end

  describe '#evaluate' do
    context 'when policies are empty' do
      it 'reports that no policy was evaluated' do
        expect(result).to match_array([{ action: :allowed, reason: :no_policies }])
      end
    end

    # One policy shared by both cases, so the only difference is the soft delete. Without the
    # first case, a policy that stopped evaluating for some other reason would still report
    # :no_rules and the second assertion would pass for the wrong reason.
    context 'with a linked policy' do
      let!(:policy) { create_firewall_policy(name: 'fw-policy', rules: [denied_mit_rule]) }

      it 'evaluates its rules' do
        expect(result).to match_array([{ action: :denied, reason: :evaluation, matched_rule: anything,
                                         matched_rules: anything, policy_name: 'fw-policy',
                                         security_policy: policy }])
      end

      context 'when every rule is soft-deleted' do
        before do
          policy.dependency_firewall_policy_rules.update_all(rule_index: -1)
        end

        it 'reports that no rule was evaluated rather than that no rule matched' do
          expect(result).to match_array([
            { action: :allowed, reason: :no_rules, policy_name: 'fw-policy', security_policy: policy }
          ])
        end
      end
    end

    # The boundary `policy.rules.none?` actually has to get right. The soft-deleted rule is the
    # denying one, so a scope that wrongly kept it would report denied instead of allowed.
    context 'when a linked policy mixes live and soft-deleted rules' do
      before do
        policy = create_firewall_policy(name: 'fw-policy', rules: [denied_mit_rule, denied_malicious_rule])
        policy.dependency_firewall_policy_rules.where(rule_index: 0).update_all(rule_index: -1)
      end

      it 'evaluates only the live rule' do
        expect(result).to match_array([
          { action: :allowed, reason: :evaluation, policy_name: 'fw-policy', security_policy: an_instance_of(Security::Policy) }
        ])
      end
    end

    context 'when config contains non-firewall policies' do
      before do
        # Use save without validation to create a record of a different type without meeting that
        # type's content schema - testing that the evaluator's type filter works correctly.
        build(:security_policy,
          security_orchestration_policy_configuration: policy_config,
          type: Security::Policy.types[:scan_execution_policy],
          content: {},
          policy_index: 0
        ).tap do |p|
          p.save!(validate: false)
          create(:security_policy_project_link, project: project, security_policy: p)
        end

        create_firewall_policy(name: 'fw-policy', rules: [denied_mit_rule], policy_index: 1)
      end

      it 'evaluates only firewall policies' do
        is_expected.to contain_exactly(include(action: :denied, policy_name: 'fw-policy'))
      end
    end

    context 'when license matches a denied rule' do
      before do
        create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule])
      end

      it 'returns denied result' do
        is_expected.to contain_exactly(include(action: :denied, reason: :evaluation, policy_name: 'test-policy'))
      end
    end

    context 'when license matches an allowed rule' do
      before do
        create_firewall_policy(name: 'test-policy', rules: [allowed_mit_rule])
      end

      it 'returns allowed result' do
        is_expected.to contain_exactly(include(action: :allowed, reason: :evaluation, policy_name: 'test-policy'))
      end
    end

    context 'when license does not match the denial rule' do
      let(:licenses) { ['GPL-3.0'] }

      before do
        create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule])
      end

      it 'returns allowed result' do
        is_expected.to contain_exactly(include(action: :allowed, reason: :evaluation, policy_name: 'test-policy'))
      end
    end

    context 'when purl is in the rule exceptions list' do
      before do
        create_firewall_policy(name: 'test-policy',
          rules: [
            {
              type: 'license',
              denied: [{ name: 'MIT' }],
              exceptions: [{ purl: 'pkg:npm/lodash@4.17.21' }]
            }
          ])
      end

      it 'returns exception result for the excepted purl' do
        is_expected.to contain_exactly(include(action: :allowed, reason: :exception, policy_name: 'test-policy'))
      end
    end

    context 'when user is in the policy bypass list' do
      let!(:policy) do
        create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule],
          bypass_settings: { users: [{ id: user.id }], access_tokens: [] })
      end

      it 'returns user bypassed result with the bypassed policy record' do
        is_expected.to contain_exactly(
          include(action: :allowed, reason: :user_bypassed, policy_name: 'test-policy', security_policy: policy)
        )
      end
    end

    context 'when user has a bypassing access token' do
      let!(:policy) do
        create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule],
          bypass_settings: {
            users: [],
            access_tokens: [{ id: create(:personal_access_token, user: user).id }]
          })
      end

      it 'returns token bypassed result with the bypassed policy record' do
        is_expected.to contain_exactly(
          include(action: :allowed, reason: :token_bypassed, policy_name: 'test-policy', security_policy: policy)
        )
      end
    end

    context 'with multiple policies' do
      before do
        create_firewall_policy(name: 'allow-policy', rules: [allowed_mit_rule], policy_index: 0)
        create_firewall_policy(name: 'deny-policy', rules: [denied_mit_rule], policy_index: 1)
      end

      it 'returns results from all policies' do
        is_expected.to contain_exactly(
          include(action: :allowed, reason: :evaluation, policy_name: 'allow-policy'),
          include(action: :denied, reason: :evaluation, policy_name: 'deny-policy')
        )
      end
    end

    # The real aggregation behind the mixed no_rules/evaluation result the enforcement service
    # unit-tests with a stubbed evaluator.
    context 'with one policy that has no live rule and one that evaluates' do
      before do
        empty = create_firewall_policy(name: 'empty-policy', rules: [denied_mit_rule], policy_index: 0)
        empty.dependency_firewall_policy_rules.update_all(rule_index: -1)
        create_firewall_policy(name: 'deny-policy', rules: [denied_mit_rule], policy_index: 1)
      end

      it 'reports each policy separately' do
        is_expected.to contain_exactly(
          include(action: :allowed, reason: :no_rules, policy_name: 'empty-policy'),
          include(action: :denied, reason: :evaluation, policy_name: 'deny-policy')
        )
      end
    end

    context 'with multiple rules where one denies and one allows' do
      let(:malicious_packages) { [{ advisory: { id: 'MAL-0001' } }] }

      before do
        create_firewall_policy(name: 'mixed-policy', rules: [allowed_mit_rule, denied_malicious_rule])
      end

      it 'returns denied result because any denying rule takes precedence' do
        is_expected.to contain_exactly(include(action: :denied, reason: :evaluation, policy_name: 'mixed-policy'))
      end
    end

    context 'with multiple rules that all deny' do
      let(:malicious_packages) { [{ advisory: { id: 'MAL-0001' } }] }

      before do
        create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule, denied_malicious_rule])
      end

      it 'returns denied result' do
        is_expected.to contain_exactly(include(action: :denied, reason: :evaluation, policy_name: 'test-policy'))
      end
    end

    context 'when enforcement_type is enforced' do
      before do
        create_firewall_policy(name: 'enforced-policy', rules: [denied_mit_rule], enforcement_type: 'enforced')
      end

      it 'returns denied result when rule denies' do
        is_expected.to contain_exactly(include(action: :denied, reason: :evaluation, policy_name: 'enforced-policy'))
      end
    end

    context 'when enforcement_type is warn' do
      context 'when rule denies' do
        before do
          create_firewall_policy(name: 'warn-policy', rules: [denied_mit_rule], enforcement_type: 'warn')
        end

        it 'returns warned result' do
          is_expected.to contain_exactly(include(action: :warned, reason: :evaluation, policy_name: 'warn-policy'))
        end
      end

      context 'when rule allows' do
        before do
          create_firewall_policy(name: 'warn-policy', rules: [allowed_mit_rule], enforcement_type: 'warn')
        end

        it 'returns allowed result' do
          is_expected.to contain_exactly(include(action: :allowed, reason: :evaluation, policy_name: 'warn-policy'))
        end
      end
    end

    context 'with multiple policies having different enforcement types' do
      before do
        create_firewall_policy(name: 'enforced-policy', rules: [denied_mit_rule],
          enforcement_type: 'enforced', policy_index: 0)
        create_firewall_policy(name: 'warn-policy', rules: [denied_mit_rule],
          enforcement_type: 'warn', policy_index: 1)
      end

      it 'returns correct action for each policy' do
        is_expected.to contain_exactly(
          include(action: :denied, policy_name: 'enforced-policy'),
          include(action: :warned, policy_name: 'warn-policy')
        )
      end
    end

    context 'with a malicious rule' do
      # The denied/allowed distinction here depends solely on malicious_packages being forwarded
      # into the rule metadata, so these also cover that forwarding.
      context 'when the package is flagged as malicious' do
        let(:malicious_packages) { [{ advisory: { id: 'MAL-0001' } }] }

        before do
          create_firewall_policy(name: 'malicious-policy', rules: [denied_malicious_rule])
        end

        it 'returns denied result' do
          is_expected.to contain_exactly(include(action: :denied, reason: :evaluation, policy_name: 'malicious-policy'))
        end
      end

      context 'when the package is flagged as malicious under warn enforcement' do
        let(:malicious_packages) { [{ advisory: { id: 'MAL-0001' } }] }

        before do
          create_firewall_policy(name: 'malicious-warn-policy', rules: [denied_malicious_rule],
            enforcement_type: 'warn')
        end

        it 'returns warned result' do
          is_expected.to contain_exactly(
            include(action: :warned, reason: :evaluation, policy_name: 'malicious-warn-policy')
          )
        end
      end

      context 'when no malicious data flags the package' do
        let(:malicious_packages) { [] }

        before do
          create_firewall_policy(name: 'malicious-policy', rules: [denied_malicious_rule])
        end

        it 'returns allowed result' do
          is_expected.to contain_exactly(
            include(action: :allowed, reason: :evaluation, policy_name: 'malicious-policy')
          )
        end
      end
    end

    context 'with a package_version rule' do
      let(:version) { '4.17.20' }
      let(:denied_package_version_rule) do
        { type: 'package_version', denied: [{ name: 'lodash', version: '4.17.20' }] }
      end

      before do
        create_firewall_policy(name: 'package-version-policy', rules: [denied_package_version_rule])
      end

      context 'when dependency_firewall_access is enabled' do
        it 'denies the exact name and version' do
          is_expected.to contain_exactly(
            include(action: :denied, reason: :evaluation, policy_name: 'package-version-policy')
          )
        end

        context 'when the version differs' do
          let(:version) { '4.17.21' }

          it 'allows the package' do
            is_expected.to contain_exactly(
              include(action: :allowed, reason: :evaluation, policy_name: 'package-version-policy')
            )
          end
        end
      end

      context 'when dependency_firewall_access is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it 'does not evaluate the policy' do
          is_expected.to be_empty
        end
      end

      context 'when dependency_firewall_package_version is disabled' do
        before do
          stub_feature_flags(dependency_firewall_package_version: false)
        end

        it 'does not evaluate the rule' do
          is_expected.to contain_exactly(include(action: :allowed, policy_name: 'package-version-policy'))
        end
      end
    end

    context 'with the matched_rule detail' do
      context 'when a rule denies' do
        before do
          create_firewall_policy(name: 'deny-policy', rules: [denied_mit_rule])
        end

        it 'includes the deciding rule in the denied result' do
          is_expected.to contain_exactly(
            include(action: :denied, matched_rule: have_attributes(type: 'license', denied_names: ['MIT']))
          )
        end
      end

      context 'when a rule denies under warn enforcement' do
        before do
          create_firewall_policy(name: 'warn-policy', rules: [denied_mit_rule], enforcement_type: 'warn')
        end

        it 'includes the deciding rule in the warned result' do
          is_expected.to contain_exactly(
            include(action: :warned, matched_rule: have_attributes(type: 'license', denied_names: ['MIT']))
          )
        end
      end

      context 'when a rule allows' do
        before do
          create_firewall_policy(name: 'allow-policy', rules: [allowed_mit_rule])
        end

        it 'does not include a matched_rule' do
          expect(result.first).not_to have_key(:matched_rule)
        end
      end
    end

    context 'with a persisted risk_severity policy' do
      before do
        create_firewall_policy(
          name: 'deny-high-volume',
          rules: [{ type: 'risk_severity', denied: [{ severity: 'high', threshold: 1 }] }]
        )
      end

      # Own subject because the file-wide subject(:result) passes no vulnerabilities: argument.
      subject(:evaluation) do
        described_class.new(project, user).evaluate(name,
          purl_type: purl_type, version: version, licenses: [], malicious_packages: [],
          vulnerabilities: [{ id: 'CVE-1', severity: 'high' }, { id: 'CVE-2', severity: 'high' }])
      end

      it 'denies and carries the tally onto the policy result' do
        expect(evaluation).to contain_exactly(
          include(action: :denied, policy_name: 'deny-high-volume',
            details: { exceeded: [{ severity: 'high', count: 2, threshold: 1 }] })
        )
      end

      context 'when the policy warns instead of enforcing' do
        before do
          create_firewall_policy(
            name: 'warn-high-volume', enforcement_type: 'warn', policy_index: 1,
            rules: [{ type: 'risk_severity', denied: [{ severity: 'high', threshold: 1 }] }]
          )
        end

        it 'carries the tally on the warned result too' do
          expect(evaluation).to include(
            include(action: :warned, policy_name: 'warn-high-volume',
              details: { exceeded: [{ severity: 'high', count: 2, threshold: 1 }] })
          )
        end
      end
    end

    context 'with the matched_rules detail' do
      let(:malicious_packages) { [{ advisory: { id: 'MAL-0001' } }] }

      context 'when several rules of one policy deny' do
        before do
          create_firewall_policy(name: 'deny-policy', rules: [denied_mit_rule, denied_malicious_rule])
        end

        it 'carries every denying rule, while matched_rule stays the first', :aggregate_failures do
          denied = result.first

          expect(denied[:matched_rules]).to contain_exactly(
            have_attributes(type: 'license'), have_attributes(type: 'malicious')
          )
          expect(denied[:matched_rule]).to eq(denied[:matched_rules].first)
        end
      end

      context 'when several rules deny under warn enforcement' do
        before do
          create_firewall_policy(name: 'warn-policy', rules: [denied_mit_rule, denied_malicious_rule],
            enforcement_type: 'warn')
        end

        it 'carries every denying rule in the warned result' do
          expect(result.first).to include(
            action: :warned,
            matched_rules: contain_exactly(have_attributes(type: 'license'), have_attributes(type: 'malicious'))
          )
        end
      end

      context 'when only one of the rules denies' do
        before do
          create_firewall_policy(name: 'deny-policy', rules: [denied_malicious_rule, allowed_mit_rule])
        end

        it 'carries only the denying rule' do
          expect(result.first[:matched_rules]).to contain_exactly(have_attributes(type: 'malicious'))
        end
      end
    end

    context 'when a package_version deny entry and a rule listed before it both deny' do
      using RSpec::Parameterized::TableSyntax

      let(:denied_lodash_entry_rule) do
        { type: 'package_version', denied: [{ name: 'lodash', version: '4.17.21' }] }
      end

      where(:enforcement_type, :action) do
        'enforced' | :denied
        'warn'     | :warned
      end

      with_them do
        before do
          create_firewall_policy(name: 'mixed-policy', rules: [denied_mit_rule, denied_lodash_entry_rule],
            enforcement_type: enforcement_type)
        end

        it 'reports the deny entry as the matched rule', :aggregate_failures do
          policy_result = result.first

          expect(policy_result).to include(action: action, matched_rule: have_attributes(type: 'package_version'))
          expect(policy_result[:matched_rules]).to match(
            [have_attributes(type: 'package_version'), have_attributes(type: 'license')]
          )
        end
      end
    end

    it 'does not produce an N+1 when iterating policies' do
      evaluator = described_class.new(project, user)

      create_list(:security_policy, 3, :dependency_firewall_policy)

      control = ActiveRecord::QueryRecorder.new { evaluator.send(:policies).each(&:rules) }

      create_list(:security_policy, 3, :dependency_firewall_policy)

      expect { evaluator.send(:policies).each(&:rules) }.not_to exceed_query_limit(control)
    end

    context 'with a release date' do
      let(:release_date) { Object.new }

      before do
        create_firewall_policy(name: 'license-policy', rules: [denied_mit_rule])
      end

      it 'passes it to each rule' do
        expect_next_instance_of(::Security::DependencyFirewallPolicies::LicenseRule) do |rule|
          expect(rule).to receive(:evaluate)
            .with(anything, metadata: hash_including(release_date: release_date)).and_call_original
        end

        described_class.new(project, user).evaluate(name,
          purl_type: purl_type, version: version, licenses: licenses, release_date: release_date)
      end
    end

    context 'without a release date' do
      before do
        create_firewall_policy(name: 'license-policy', rules: [denied_mit_rule])
      end

      it 'passes nil to each rule' do
        expect_next_instance_of(::Security::DependencyFirewallPolicies::LicenseRule) do |rule|
          expect(rule).to receive(:evaluate)
            .with(anything, metadata: hash_including(release_date: nil)).and_call_original
        end

        result
      end
    end
  end

  describe 'package_version rules' do
    let(:evaluator) { described_class.new(project, user) }
    let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.21' } }
    let(:license_rule) do
      ::Security::DependencyFirewallPolicies::Rule.by_type({ type: 'license', denied: [{ name: 'MIT' }] })
    end

    let(:package_version_rule) do
      ::Security::DependencyFirewallPolicies::Rule.by_type(
        { type: 'package_version', denied: [{ name: 'lodash', version: '4.17.21' }] }
      )
    end

    let(:policy) do
      instance_double(::Security::DependencyFirewallPolicies::DependencyFirewallPolicy,
        rules: [license_rule, package_version_rule])
    end

    subject(:matching_rules) { evaluator.send(:matching_rules, policy, package, { licenses: ['MIT'] }) }

    context 'when both flags are enabled for the top-level group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_package_version: project.root_ancestor
        )
      end

      it 'evaluates every rule' do
        is_expected.to contain_exactly(
          include(action: :denied, rule: license_rule),
          include(action: :denied, rule: package_version_rule)
        )
      end
    end

    context 'when dependency_firewall_access is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
      end

      it 'skips only the package_version rule' do
        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end

    context 'when dependency_firewall_access is enabled for an unrelated group' do
      before do
        stub_feature_flags(dependency_firewall_access: create(:group))
      end

      it 'skips only the package_version rule' do
        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end

    context 'when only the access flag is enabled for the top-level group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_package_version: false
        )
      end

      it 'skips only the package_version rule' do
        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end

    context 'when the package_version flag is enabled for an unrelated group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_package_version: create(:group)
        )
      end

      it 'skips only the package_version rule' do
        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end
  end

  describe 'age rules' do
    let(:evaluator) { described_class.new(project, user) }
    let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.21' } }
    let(:license_rule) do
      ::Security::DependencyFirewallPolicies::Rule.by_type({ type: 'license', denied: [{ name: 'MIT' }] })
    end

    let(:age_rule) do
      ::Security::DependencyFirewallPolicies::Rule.by_type(
        { type: 'age', age_unknown: 'warn', denied: [{ newer_than: 3 }] }
      )
    end

    # A double, because these examples only need the rules of one policy.
    let(:policy) do
      instance_double(::Security::DependencyFirewallPolicies::DependencyFirewallPolicy,
        rules: [license_rule, age_rule])
    end

    subject(:matching_rules) { evaluator.send(:matching_rules, policy, package, { licenses: ['MIT'] }) }

    shared_examples 'skips only the age rule' do
      it 'does not evaluate the age rule', :aggregate_failures do
        expect(age_rule).not_to receive(:evaluate)

        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end

    context 'when both flags are enabled for the top-level group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_age_rule: project.root_ancestor
        )
      end

      # Age rules fall back to the base rule class, which returns no result for this package.
      it 'evaluates every rule', :aggregate_failures do
        expect(age_rule).to receive(:evaluate).and_call_original

        is_expected.to contain_exactly(include(action: :denied, rule: license_rule))
      end
    end

    context 'when dependency_firewall_access is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
      end

      it_behaves_like 'skips only the age rule'
    end

    context 'when dependency_firewall_access is enabled for an unrelated group' do
      before do
        stub_feature_flags(dependency_firewall_access: create(:group))
      end

      it_behaves_like 'skips only the age rule'
    end

    context 'when only the access flag is enabled for the top-level group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_age_rule: false
        )
      end

      it_behaves_like 'skips only the age rule'
    end

    context 'when the age rule flag is enabled for an unrelated group' do
      before do
        stub_feature_flags(
          dependency_firewall_access: project.root_ancestor,
          dependency_firewall_age_rule: create(:group)
        )
      end

      it_behaves_like 'skips only the age rule'
    end
  end

  describe '#release_date_required?' do
    let(:evaluator) { described_class.new(project, user) }

    subject(:release_date_required) { evaluator.release_date_required? }

    def evaluate_package(evaluator)
      evaluator.evaluate(name, purl_type: purl_type, version: version, licenses: licenses)
    end

    context 'when no policy is linked' do
      it { is_expected.to be(false) }
    end

    it 'reads the rules of every policy in one query' do
      create_firewall_policy(name: 'policy-0', rules: [denied_mit_rule], policy_index: 0)
      control = ActiveRecord::QueryRecorder.new { described_class.new(project, user).release_date_required? }

      create_firewall_policy(name: 'policy-1', rules: [denied_mit_rule], policy_index: 1)

      expect { described_class.new(project, user).release_date_required? }.not_to exceed_query_limit(control)
    end

    context 'when the linked policy has only license rules' do
      before do
        create_firewall_policy(name: 'license-policy', rules: [denied_mit_rule])
      end

      it { is_expected.to be(false) }
    end

    context 'when the linked policy has an age rule' do
      let(:age_rule) { { type: 'age', age_unknown: 'warn', denied: [{ newer_than: 3 }] } }

      before do
        create_firewall_policy(name: 'age-policy', rules: [denied_mit_rule, age_rule])
      end

      it { is_expected.to be(true) }

      it 'adds no queries to the evaluation that follows', :aggregate_failures do
        evaluate_package(described_class.new(project, user))
        control = ActiveRecord::QueryRecorder.new { evaluate_package(described_class.new(project, user)) }

        required = nil
        expect do
          required = evaluator.release_date_required?
          evaluate_package(evaluator)
        end.not_to exceed_query_limit(control)
        expect(required).to be(true)
      end

      context 'when the age rule flag is disabled' do
        before do
          stub_feature_flags(dependency_firewall_age_rule: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when dependency_firewall_access is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#bypassed?' do
    subject(:evaluator) { described_class.new(project, user) }

    it 'is false without policies' do
      expect(evaluator.bypassed?).to be(false)
    end

    it 'is false when no policy bypasses the user' do
      create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule])

      expect(evaluator.bypassed?).to be(false)
    end

    it 'is true when one of several policies lists the user' do
      create_firewall_policy(name: 'plain-policy', rules: [denied_mit_rule], policy_index: 0)
      create_firewall_policy(name: 'bypass-policy', rules: [denied_mit_rule], policy_index: 1,
        bypass_settings: { users: [{ id: user.id }], access_tokens: [] })

      expect(evaluator.bypassed?).to be(true)
    end

    it 'is true when the user has a bypassing access token' do
      create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule],
        bypass_settings: { users: [], access_tokens: [{ id: create(:personal_access_token, user: user).id }] })

      expect(evaluator.bypassed?).to be(true)
    end

    it 'is false when the listed access token is revoked' do
      token = create(:personal_access_token, :revoked, user: user)
      create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule],
        bypass_settings: { users: [], access_tokens: [{ id: token.id }] })

      expect(evaluator.bypassed?).to be(false)
    end

    it 'checks the access tokens once when the policies are evaluated afterwards' do
      create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule],
        bypass_settings: { users: [], access_tokens: [{ id: create(:personal_access_token).id }] })
      evaluator.bypassed?

      recorder = ActiveRecord::QueryRecorder.new do
        evaluator.evaluate(name, purl_type: purl_type, version: version, licenses: licenses)
      end

      expect(recorder.log).to all(exclude('personal_access_tokens'))
    end

    it 'does not load the rules' do
      create_firewall_policy(name: 'test-policy', rules: [denied_mit_rule])

      recorder = ActiveRecord::QueryRecorder.new { evaluator.bypassed? }

      expect(recorder.log).to all(exclude('dependency_firewall_policy_rules'))
    end
  end

  describe '#policy_checksums' do
    subject(:evaluator) { described_class.new(project, user) }

    it 'is empty without policies' do
      expect(evaluator.policy_checksums).to eq([])
    end

    it 'returns the sorted checksums of the enabled policies' do
      policies = [0, 1].map do |index|
        create_firewall_policy(name: "policy-#{index}", rules: [denied_mit_rule], policy_index: index)
      end
      create(:security_policy, :dependency_firewall_policy, enabled: false,
        security_orchestration_policy_configuration: policy_config, policy_index: 2, linked_projects: [project])

      expect(evaluator.policy_checksums).to eq(policies.map(&:checksum).sort)
    end
  end

  describe 'rule loading' do
    def evaluate
      described_class.new(project, user).evaluate(name, purl_type: purl_type, licenses: licenses)
    end

    it 'loads the rules of every policy in one query' do
      create_firewall_policy(name: 'policy-0', rules: [denied_mit_rule], policy_index: 0)
      control = ActiveRecord::QueryRecorder.new { evaluate }

      create_firewall_policy(name: 'policy-1', rules: [denied_mit_rule], policy_index: 1)

      expect { evaluate }.not_to exceed_query_limit(control)
    end
  end
end
