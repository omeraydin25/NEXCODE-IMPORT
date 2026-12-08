# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project.dependencyFirewallRuleActivity', feature_category: :dependency_firewall do
  include GraphqlHelpers

  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, group: group, developers: user) }
  let_it_be(:policy_project) { create(:project, group: group, developers: user) }
  let_it_be(:configuration) do
    create(:security_orchestration_policy_configuration, :namespace, namespace: group,
      security_policy_management_project: policy_project)
  end

  let_it_be(:policy) do
    create(:security_policy, :dependency_firewall_policy,
      security_orchestration_policy_configuration: configuration, name: 'Block GPL')
  end

  let_it_be(:rule) { create(:dependency_firewall_policy_rule, security_policy: policy) }

  let(:fields) do
    'policyName enabled blockedCount lastModified { at } ' \
      'source { ... on GroupSecurityPolicySource { inherited namespace { id name } } }'
  end

  let(:query) do
    graphql_query_for(
      :project, { full_path: project.full_path },
      query_graphql_field(:dependency_firewall_rule_activity, {}, fields)
    )
  end

  let(:current_user) { user }

  subject(:activity) do
    post_graphql(query, current_user: current_user)
    graphql_data_at(:project, :dependency_firewall_rule_activity)
  end

  before do
    stub_licensed_features(security_orchestration_policies: true, dependency_firewall: true)
  end

  it 'returns the rule with activity recorded for the project, inherited from the group' do
    create(:dependency_firewall_activity_stat,
      dependency_firewall_policy_rule: rule, project: project, outcome: :blocked, count: 7)

    expect(activity).to contain_exactly(
      a_hash_including(
        'policyName' => 'Block GPL',
        'blockedCount' => 7,
        'source' => a_hash_including(
          'inherited' => true,
          'namespace' => a_hash_including('name' => group.name)
        )
      )
    )
  end

  context 'with an inherited package_version rule' do
    let_it_be(:package_version_rule) do
      create(:dependency_firewall_policy_rule, security_policy: policy,
        type: Security::DependencyFirewallPolicyRule.types[:package_version],
        content: { denied: [{ name: 'left-pad', version: '1.3.0' }] })
    end

    let(:fields) { 'ruleType packageVersionEntries { name version }' }

    context 'when the dependency_firewall_package_version flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_package_version: group)
      end

      it 'returns its entries to a project developer' do
        expect(activity).to include(
          {
            'ruleType' => 'PACKAGE_VERSION',
            'packageVersionEntries' => [{ 'name' => 'left-pad', 'version' => '1.3.0' }]
          }
        )
      end
    end

    context 'when the dependency_firewall_package_version flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_package_version: false)
      end

      it 'returns null for its entries' do
        expect(activity).to include({ 'ruleType' => 'PACKAGE_VERSION', 'packageVersionEntries' => nil })
      end
    end
  end

  context 'with policies from both its subgroup and the top-level group' do
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup, developers: user) }
    let_it_be(:subgroup_configuration) do
      create(:security_orchestration_policy_configuration, :namespace, namespace: subgroup,
        security_policy_management_project: create(:project, group: subgroup, developers: user))
    end

    let_it_be(:subgroup_policy) do
      create(:security_policy, :dependency_firewall_policy,
        security_orchestration_policy_configuration: subgroup_configuration, name: 'Subgroup policy')
    end

    let_it_be(:subgroup_rule) { create(:dependency_firewall_policy_rule, security_policy: subgroup_policy) }

    it_behaves_like 'loading the security policy projects of all rule sources at once', :project do
      let(:container) { subgroup_project }
    end
  end

  it 'excludes activity recorded against projects other than this one' do
    other_project = create(:project, group: group)
    create(:dependency_firewall_activity_stat,
      dependency_firewall_policy_rule: rule, project: other_project, outcome: :blocked, count: 99)

    expect(activity.first['blockedCount']).to eq(0)
  end

  it 'exposes the policy last-modified timestamp' do
    expect(activity.first.dig('lastModified', 'at')).to be_present
  end

  context 'with a disabled policy inherited from the group' do
    let_it_be(:disabled_policy) do
      create(:security_policy, :dependency_firewall_policy,
        security_orchestration_policy_configuration: configuration,
        name: 'Disabled Policy', enabled: false, policy_index: 1)
    end

    let_it_be(:disabled_rule) { create(:dependency_firewall_policy_rule, security_policy: disabled_policy) }

    it 'lists the disabled rule flagged as disabled', :aggregate_failures do
      by_name = activity.index_by { |item| item['policyName'] }

      expect(by_name['Disabled Policy']['enabled']).to be(false)
      expect(by_name['Block GPL']['enabled']).to be(true)
    end
  end

  context 'when the dependency_firewall_access feature flag is disabled' do
    before do
      stub_feature_flags(dependency_firewall_access: false)
    end

    it { is_expected.to eq([]) }
  end

  context 'when the dependency_firewall licensed feature is unavailable' do
    before do
      stub_licensed_features(security_orchestration_policies: true, dependency_firewall: false)
    end

    it { is_expected.to eq([]) }
  end

  context 'when the user cannot read security orchestration policies' do
    let(:current_user) { create(:user) }

    it { is_expected.to be_nil }
  end

  context 'with a granular personal access token' do
    let(:boundary_object) { project }
    let(:fields) { 'policyName' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_security_policy] do
      let(:skipped_data_path) { [:project, :dependency_firewall_rule_activity, 0, :policy_name] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project dependency_firewall_rule_activity] }
    end

    context 'when the query asks for the scope and the source of the policy' do
      let(:fields) { 'scope { matchMode } source { ... on GroupSecurityPolicySource { inherited } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_security_policy] do
        let(:skipped_data_path) { [:project, :dependency_firewall_rule_activity, 0, :scope, :match_mode] }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_security_policy] do
        let(:skipped_data_path) { [:project, :dependency_firewall_rule_activity, 0, :source, :inherited] }
      end
    end

    context 'when the query asks for the activity summary' do
      let(:query) do
        graphql_query_for(
          :project, { full_path: project.full_path },
          query_graphql_field(:dependency_firewall_activity_summary, {}, 'blocked activeRules')
        )
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_security_policy] do
        let(:skipped_data_path) { %i[project dependency_firewall_activity_summary active_rules] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project dependency_firewall_activity_summary] }
      end
    end
  end

  describe 'dependencyFirewallActivitySummary call limit' do
    let_it_be(:other_project) { create(:project, group: group, developers: user) }

    let(:query) do
      <<~GQL
        query {
          first: project(fullPath: "#{project.full_path}") { dependencyFirewallActivitySummary { blocked } }
          second: project(fullPath: "#{other_project.full_path}") { dependencyFirewallActivitySummary { blocked } }
        }
      GQL
    end

    it 'can be resolved for only one project per request' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(
        '"dependencyFirewallActivitySummary" field can be requested only for 1 Project(s) at a time.'
      )
    end
  end

  describe 'dependencyFirewallActivitySummary prevented package stats' do
    let(:prevented_fields) do
      'vulnerabilitiesPrevented vulnerabilitiesPreventedBySeverity { severity count } ' \
        'maliciousPackagesPrevented maliciousPackagesWarnedOnly ' \
        'licenseRisksPrevented licenseRisksWarnedOnly'
    end

    let(:summary_query) do
      graphql_query_for(
        :project, { full_path: project.full_path },
        query_graphql_field(:dependency_firewall_activity_summary, {}, prevented_fields)
      )
    end

    subject(:summary) do
      post_graphql(summary_query, current_user: current_user)
      graphql_data_at(:project, :dependency_firewall_activity_summary)
    end

    context 'with ledger rows in the window' do
      before do
        create(:dependency_firewall_prevented_package, project: project,
          identifier: 'pkg:npm/lic-a@1', last_blocked_at: 1.day.ago)
        create(:dependency_firewall_prevented_package, :warned_only, project: project,
          identifier: 'pkg:npm/lic-b@1', last_warned_at: 1.day.ago)
        create(:dependency_firewall_prevented_package, :malicious, project: project,
          identifier: 'pkg:npm/mal-a@1', last_blocked_at: 1.day.ago)
        create(:dependency_firewall_prevented_package, :risk_severity, project: project,
          identifier: 'pkg:npm/vuln-a@1', severity: :high, last_blocked_at: 1.day.ago)
        create(:dependency_firewall_prevented_package, :risk_severity, project: project,
          identifier: 'pkg:npm/vuln-b@1', severity: :critical, last_blocked_at: 1.day.ago)
        # Another project in the same group must not count here.
        create(:dependency_firewall_prevented_package, project: create(:project, group: group),
          identifier: 'pkg:npm/other@1', last_blocked_at: 1.day.ago)
        # Blocked before the default window starts, so it must not count.
        create(:dependency_firewall_prevented_package, project: project,
          identifier: 'pkg:npm/lic-old@1', last_blocked_at: 30.days.ago)
      end

      it 'returns distinct prevented counts for the project with the severity breakdown, most severe first' do
        expect(summary).to match(
          'vulnerabilitiesPrevented' => 2,
          'vulnerabilitiesPreventedBySeverity' => [
            { 'severity' => 'CRITICAL', 'count' => 1 },
            { 'severity' => 'HIGH', 'count' => 1 }
          ],
          'maliciousPackagesPrevented' => 1,
          'maliciousPackagesWarnedOnly' => 0,
          'licenseRisksPrevented' => 1,
          'licenseRisksWarnedOnly' => 1
        )
      end
    end

    context 'with no ledger rows' do
      it 'returns zeroes with an empty breakdown' do
        expect(summary).to eq(
          'vulnerabilitiesPrevented' => 0,
          'vulnerabilitiesPreventedBySeverity' => [],
          'maliciousPackagesPrevented' => 0,
          'maliciousPackagesWarnedOnly' => 0,
          'licenseRisksPrevented' => 0,
          'licenseRisksWarnedOnly' => 0
        )
      end
    end

    context 'when the dependency_firewall_access flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
        create(:dependency_firewall_prevented_package, project: project,
          identifier: 'pkg:npm/lic-a@1', last_blocked_at: 1.day.ago)
      end

      it 'returns null prevented stats despite existing ledger rows' do
        expect(summary).to eq(
          'vulnerabilitiesPrevented' => nil,
          'vulnerabilitiesPreventedBySeverity' => nil,
          'maliciousPackagesPrevented' => nil,
          'maliciousPackagesWarnedOnly' => nil,
          'licenseRisksPrevented' => nil,
          'licenseRisksWarnedOnly' => nil
        )
      end
    end
  end

  describe 'dependencyFirewallActivitySummary enforcement status', :freeze_time do
    let(:top_level_group) { group }
    let(:enforcement_status) do
      post_graphql(
        graphql_query_for(
          :project, { full_path: project.full_path },
          query_graphql_field(:dependency_firewall_activity_summary, {},
            'enforcementStatus { state reason since changedBy { id } }')
        ),
        current_user: current_user
      )
      graphql_data_at(:project, :dependency_firewall_activity_summary, :enforcement_status)
    end

    it_behaves_like 'a dependency firewall monitoring status of the top-level group'
  end
end
