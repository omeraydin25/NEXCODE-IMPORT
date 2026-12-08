# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group.dependencyFirewallRuleActivity', feature_category: :dependency_firewall do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group, owners: user) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:policy_project) { create(:project, group: group) }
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
    'id ruleType policyName enabled mode blockedCount warnedCount activityCount sourceRelationship ' \
      'lastModified { at by { id name } } ' \
      'scope { excludingPersonalProjects excludingProjects { nodes { id name } } } ' \
      'source { ... on GroupSecurityPolicySource { inherited namespace { id name } } ' \
      '... on ProjectSecurityPolicySource { project { id name } } }'
  end

  let(:query) do
    graphql_query_for(
      :group, { full_path: group.full_path },
      query_graphql_field(:dependency_firewall_rule_activity, {}, fields)
    )
  end

  let(:current_user) { user }

  subject(:activity) do
    post_graphql(query, current_user: current_user)
    graphql_data_at(:group, :dependency_firewall_rule_activity)
  end

  before do
    stub_licensed_features(security_orchestration_policies: true, dependency_firewall: true)
  end

  context 'with recorded block activity' do
    before do
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :blocked, count: 5)
    end

    it 'returns the rule with its blocked activity' do
      expect(activity).to contain_exactly(
        a_hash_including(
          'policyName' => 'Block GPL',
          'ruleType' => 'LICENSE',
          'mode' => 'ENFORCE',
          'blockedCount' => 5,
          'warnedCount' => 0,
          'activityCount' => 5
        )
      )
    end

    it 'excludes activity from projects outside the group' do
      other_project = create(:project)
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: other_project, outcome: :blocked, count: 99)

      expect(activity.first['blockedCount']).to eq(5)
    end
  end

  context 'with a malicious rule in scope' do
    let_it_be(:malicious_rule) do
      create(:dependency_firewall_policy_rule, security_policy: policy,
        type: Security::DependencyFirewallPolicyRule.types[:malicious],
        content: { denied: [{ is_malicious: true }] })
    end

    it 'serializes the rule type as MALICIOUS instead of raising', :aggregate_failures do
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: malicious_rule, project: project, outcome: :blocked, count: 4)

      malicious = activity.find { |rule_activity| rule_activity['ruleType'] == 'MALICIOUS' }

      expect(malicious).to be_present
      expect(malicious['blockedCount']).to eq(4)
    end
  end

  # The finder materialises every applicable rule regardless of activity, so this row reaches enum
  # coercion even though it has never fired. An unlisted value would fail the whole query, not just
  # this row.
  context 'with a risk_severity rule in scope that has no activity' do
    let_it_be(:risk_severity_rule) do
      create(:dependency_firewall_policy_rule, security_policy: policy,
        type: Security::DependencyFirewallPolicyRule.types[:risk_severity],
        content: { denied: [{ severity: 'high', threshold: 10 }] })
    end

    it 'serializes the rule type as RISK_SEVERITY instead of raising', :aggregate_failures do
      risk_severity = activity.find { |rule_activity| rule_activity['ruleType'] == 'RISK_SEVERITY' }

      expect(risk_severity).to be_present
      expect(risk_severity['activityCount']).to eq(0)
    end

    it 'still returns the other rules in the group' do
      expect(activity.pluck('ruleType')).to include('LICENSE')
    end
  end

  context 'with a package_version rule in scope' do
    let_it_be(:package_version_rule) do
      create(:dependency_firewall_policy_rule, security_policy: policy,
        type: Security::DependencyFirewallPolicyRule.types[:package_version],
        content: {
          denied: [
            { name: 'left-pad', version: '1.3.0', reason: 'CVE-2026-0001',
              reference_link: 'https://example.com/advisories/left-pad' },
            { name: 'lodash', version: '4.17.20' }
          ]
        })
    end

    let(:fields) { 'ruleType packageVersionEntries { name version reason referenceLink }' }

    let(:entries_by_type) { activity.to_h { |row| [row['ruleType'], row['packageVersionEntries']] } }

    context 'when the dependency_firewall_package_version flag is enabled for the group' do
      before do
        stub_feature_flags(dependency_firewall_package_version: group)
      end

      it 'returns the entries of the package_version rule and null for other rules', :aggregate_failures do
        expect(entries_by_type['PACKAGE_VERSION']).to eq([
          { 'name' => 'left-pad', 'version' => '1.3.0', 'reason' => 'CVE-2026-0001',
            'referenceLink' => 'https://example.com/advisories/left-pad' },
          { 'name' => 'lodash', 'version' => '4.17.20', 'reason' => nil, 'referenceLink' => nil }
        ])
        expect(entries_by_type['LICENSE']).to be_nil
      end
    end

    context 'when the dependency_firewall_package_version flag is enabled only for another group' do
      before do
        stub_feature_flags(dependency_firewall_package_version: create(:group))
      end

      it 'returns null for the package_version rule' do
        expect(entries_by_type['PACKAGE_VERSION']).to be_nil
      end
    end

    context 'when the dependency_firewall_package_version flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_package_version: false)
      end

      it 'returns null for the package_version rule' do
        expect(entries_by_type['PACKAGE_VERSION']).to be_nil
      end
    end

    context 'when the dependency_firewall_access flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_package_version: group, dependency_firewall_access: false)
      end

      it 'returns null for the package_version rule' do
        expect(entries_by_type['PACKAGE_VERSION']).to be_nil
      end
    end
  end

  context 'when a to date is given on the same day activity was recorded' do
    let(:query) do
      graphql_query_for(
        :group, { full_path: group.full_path },
        query_graphql_field(:dependency_firewall_rule_activity, { to: Date.current.iso8601 }, fields)
      )
    end

    it 'includes activity recorded later that day (to is treated as end-of-day)' do
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :blocked,
        count: 3, stat_time: Date.current.beginning_of_day + 12.hours)

      expect(activity.first['blockedCount']).to eq(3)
    end
  end

  context 'with the default (last 7 days) window' do
    around do |example|
      travel_to(Time.utc(2026, 7, 10, 12, 0, 0)) { example.run }
    end

    it 'counts activity within the 7-day window and excludes older activity', :aggregate_failures do
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :blocked,
        count: 5, stat_time: 6.days.ago.beginning_of_day)
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :blocked,
        count: 8, stat_time: 8.days.ago)

      expect(activity.first['blockedCount']).to eq(5)
    end
  end

  context 'when from is after to' do
    let(:query) do
      graphql_query_for(
        :group, { full_path: group.full_path },
        query_graphql_field(:dependency_firewall_rule_activity,
          { from: Date.current.iso8601, to: 3.days.ago.to_date.iso8601 }, fields)
      )
    end

    it 'returns an argument error' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include('`from` must be on or before `to`')
    end
  end

  context 'without recorded activity' do
    it 'still lists the active rule with zero counts' do
      expect(activity).to contain_exactly(
        a_hash_including('blockedCount' => 0, 'warnedCount' => 0, 'activityCount' => 0)
      )
    end
  end

  context 'with a disabled policy' do
    let_it_be(:disabled_policy) do
      create(:security_policy, :dependency_firewall_policy,
        security_orchestration_policy_configuration: configuration,
        name: 'Disabled Policy', enabled: false, policy_index: 1)
    end

    let_it_be(:disabled_rule) { create(:dependency_firewall_policy_rule, security_policy: disabled_policy) }

    it 'lists the disabled rule flagged as disabled alongside enabled ones', :aggregate_failures do
      by_name = activity.index_by { |item| item['policyName'] }

      expect(by_name.keys).to include('Block GPL', 'Disabled Policy')
      expect(by_name['Disabled Policy']['enabled']).to be(false)
      expect(by_name['Block GPL']['enabled']).to be(true)
    end
  end

  describe 'last modified' do
    it 'exposes the policy last-modified timestamp' do
      expect(activity.first.dig('lastModified', 'at')).to be_present
    end

    it 'exposes the user who last modified the policy YAML', :aggregate_failures do
      editor = create(:user, name: 'Policy Editor')
      allow_next_found_instance_of(Security::OrchestrationPolicyConfiguration) do |config|
        allow(config).to receive(:policy_last_updated_by).and_return(editor)
      end

      expect(activity.first.dig('lastModified', 'by')).to include('name' => 'Policy Editor')
    end
  end

  it 'returns the policy source for a policy owned by the group (direct)', :aggregate_failures do
    rule_activity = activity.first

    expect(rule_activity['source']['inherited']).to be(false)
    expect(rule_activity['source']['namespace']).to include('name' => group.name)
    expect(rule_activity['sourceRelationship']).to eq('DIRECT')
  end

  context 'with policies defined below the group (subgroup and project)' do
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_policy_project) { create(:project, group: subgroup) }
    let_it_be(:subgroup_configuration) do
      create(:security_orchestration_policy_configuration, :namespace, namespace: subgroup,
        security_policy_management_project: subgroup_policy_project)
    end

    let_it_be(:subgroup_policy) do
      create(:security_policy, :dependency_firewall_policy,
        security_orchestration_policy_configuration: subgroup_configuration, name: 'Subgroup policy')
    end

    let_it_be(:subgroup_rule) { create(:dependency_firewall_policy_rule, security_policy: subgroup_policy) }

    let_it_be(:project_policy_project) { create(:project, group: group) }
    let_it_be(:project_configuration) do
      create(:security_orchestration_policy_configuration, project: project,
        security_policy_management_project: project_policy_project)
    end

    let_it_be(:project_policy) do
      create(:security_policy, :dependency_firewall_policy,
        security_orchestration_policy_configuration: project_configuration, name: 'Project policy')
    end

    let_it_be(:project_rule) { create(:dependency_firewall_policy_rule, security_policy: project_policy) }

    it 'includes rules from subgroup and project policies as descendant sources', :aggregate_failures do
      by_name = activity.index_by { |item| item['policyName'] }

      expect(by_name.keys).to include('Block GPL', 'Subgroup policy', 'Project policy')
      expect(by_name['Subgroup policy']['sourceRelationship']).to eq('DESCENDANT')
      expect(by_name['Project policy']['sourceRelationship']).to eq('DESCENDANT')
    end

    it 'links each descendant source to its defining namespace or project', :aggregate_failures do
      by_name = activity.index_by { |item| item['policyName'] }

      expect(by_name['Subgroup policy']['source']['namespace']).to include('name' => subgroup.name)
      expect(by_name['Project policy']['source']['project']).to include('name' => project.name)
    end

    context 'when the query selects the security policy project of each source' do
      let(:fields) do
        'policyName source { ... on GroupSecurityPolicySource { namespace { securityPolicyProject { fullPath } } } ' \
          '... on ProjectSecurityPolicySource { project { securityPolicyProject { fullPath } } } }'
      end

      def policy_project_by_policy_name
        activity.to_h do |item|
          source = item.dig('source', 'namespace') || item.dig('source', 'project')
          [item['policyName'], source['securityPolicyProject']]
        end
      end

      it 'returns the security policy project of each source\'s own configuration' do
        expect(policy_project_by_policy_name).to eq(
          'Block GPL' => { 'fullPath' => policy_project.full_path },
          'Subgroup policy' => { 'fullPath' => subgroup_policy_project.full_path },
          'Project policy' => { 'fullPath' => project_policy_project.full_path }
        )
      end

      it_behaves_like 'loading the security policy projects of all rule sources at once', :group do
        let(:container) { group }
      end

      context 'when the query also selects each source\'s full path' do
        let(:fields) do
          source_fields = 'id fullPath securityPolicyProject { fullPath }'
          "source { ... on GroupSecurityPolicySource { namespace { #{source_fields} } } " \
            "... on ProjectSecurityPolicySource { project { #{source_fields} } } }"
        end

        def create_rule_source(*traits, **source)
          configuration = create(:security_orchestration_policy_configuration, *traits, **source,
            security_policy_management_project: create(:project, group: group))
          policy = create(:security_policy, :dependency_firewall_policy,
            security_orchestration_policy_configuration: configuration)
          create(:dependency_firewall_policy_rule, security_policy: policy)
        end

        def route_query_count(recorder)
          recorder.log.count { |sql| sql.include?('FROM "routes"') }
        end

        it 'adds no queries per project policy configuration' do
          post_graphql(query, current_user: current_user) # warm-up
          control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

          create_rule_source(project: create(:project, group: group))

          # Each configuration loads its last merged MR until https://gitlab.com/gitlab-org/gitlab/-/issues/605638.
          expect { post_graphql(query, current_user: current_user) }
            .not_to exceed_query_limit(control).ignoring(/FROM "merge_requests"/)
        end

        it 'adds no route queries per subgroup policy configuration' do
          create_rule_source(:namespace, namespace: create(:group, parent: group))
          post_graphql(query, current_user: current_user) # warm-up
          control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

          2.times { create_rule_source(:namespace, namespace: create(:group, parent: group)) }
          recorder = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

          expect(route_query_count(recorder)).to eq(route_query_count(control))
        end
      end

      context 'with a policy project the user cannot read' do
        let_it_be(:other_subgroup) { create(:group, parent: group) }
        let_it_be(:unreadable_configuration) do
          create(:security_orchestration_policy_configuration, :namespace, namespace: other_subgroup,
            security_policy_management_project: create(:project, :private, group: create(:group)))
        end

        let_it_be(:unreadable_policy) do
          create(:security_policy, :dependency_firewall_policy,
            security_orchestration_policy_configuration: unreadable_configuration, name: 'Other subgroup policy')
        end

        let_it_be(:unreadable_rule) { create(:dependency_firewall_policy_rule, security_policy: unreadable_policy) }

        it 'returns null for that source and the policy project of the others' do
          expect(policy_project_by_policy_name).to include(
            'Other subgroup policy' => nil,
            'Subgroup policy' => { 'fullPath' => subgroup_policy_project.full_path }
          )
        end
      end
    end
  end

  context 'when viewed from a subgroup that inherits the policy' do
    let_it_be(:subgroup) { create(:group, parent: group, owners: user) }

    let(:query) do
      graphql_query_for(
        :group, { full_path: subgroup.full_path },
        query_graphql_field(:dependency_firewall_rule_activity, {}, fields)
      )
    end

    it 'marks the rule as inherited from the ancestor group', :aggregate_failures do
      post_graphql(query, current_user: current_user)
      rule_activity = graphql_data_at(:group, :dependency_firewall_rule_activity).first

      expect(rule_activity['source']['inherited']).to be(true)
      expect(rule_activity['source']['namespace']).to include('name' => group.name)
      expect(rule_activity['sourceRelationship']).to eq('INHERITED_ONLY')
    end
  end

  context "with a policy scoped to exclude a project" do
    let_it_be(:excluded_project) { create(:project, group: group) }

    before do
      Security::Policy.find(policy.id).update!(scope: { projects: { excluding: [{ id: excluded_project.id }] } })
    end

    it 'resolves the policy scope, including excluded projects' do
      scope = activity.first['scope']

      expect(scope['excludingProjects']['nodes']).to contain_exactly(
        a_hash_including('name' => excluded_project.name)
      )
    end
  end

  it 'does not produce N+1 queries as more rules are added' do
    create(:dependency_firewall_activity_stat,
      dependency_firewall_policy_rule: rule, project: project, outcome: :blocked, count: 5)

    baseline = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

    extra_rule = create(:dependency_firewall_policy_rule, security_policy: policy)
    create(:dependency_firewall_activity_stat,
      dependency_firewall_policy_rule: extra_rule, project: project, outcome: :warned, count: 2)

    expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(baseline)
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
    let(:boundary_object) { group }
    let(:fields) { 'policyName lastModified { at }' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_security_policy] do
      let(:skipped_data_path) { [:group, :dependency_firewall_rule_activity, 0, :policy_name] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_security_policy] do
      let(:skipped_data_path) { [:group, :dependency_firewall_rule_activity, 0, :last_modified, :at] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group dependency_firewall_rule_activity] }
    end

    context 'when the query asks a subgroup for the scope and the source of the policy it inherits' do
      let_it_be(:subgroup) { create(:group, parent: group, owners: user) }

      let(:boundary_object) { subgroup }
      let(:fields) { 'scope { matchMode } source { ... on GroupSecurityPolicySource { inherited } }' }
      let(:query) do
        graphql_query_for(
          :group, { full_path: subgroup.full_path },
          query_graphql_field(:dependency_firewall_rule_activity, {}, fields)
        )
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_security_policy] do
        let(:skipped_data_path) { [:group, :dependency_firewall_rule_activity, 0, :scope, :match_mode] }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_security_policy] do
        let(:skipped_data_path) { [:group, :dependency_firewall_rule_activity, 0, :source, :inherited] }
      end
    end
  end

  describe 'dependencyFirewallActivitySummary' do
    let(:summary_query) do
      graphql_query_for(
        :group, { full_path: group.full_path },
        query_graphql_field(:dependency_firewall_activity_summary, {},
          'blocked warned allowed totalTriggers activeRules blockingRules warningRules')
      )
    end

    before do
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :blocked, count: 3)
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: rule, project: project, outcome: :warned, count: 2)
      create(:dependency_firewall_activity_stat,
        dependency_firewall_policy_rule: nil, project: project, outcome: :allowed, count: 95)
    end

    it 'returns server-side outcome totals and the summed total triggers' do
      post_graphql(summary_query, current_user: current_user)
      summary = graphql_data_at(:group, :dependency_firewall_activity_summary)

      expect(summary).to eq(
        'blocked' => 3, 'warned' => 2, 'allowed' => 95, 'totalTriggers' => 100,
        'activeRules' => 1, 'blockingRules' => 1, 'warningRules' => 0
      )
    end

    context 'with a granular personal access token' do
      let(:boundary_object) { group }
      let(:request) { post_graphql(summary_query, token: { personal_access_token: pat }) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_security_policy] do
        let(:skipped_data_path) { %i[group dependency_firewall_activity_summary blocked] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group dependency_firewall_activity_summary] }
      end

      context 'when selecting enforcementStatus', :saas_dependency_firewall do
        let(:summary_query) do
          graphql_query_for(
            :group, { full_path: group.full_path },
            query_graphql_field(:dependency_firewall_activity_summary, {}, 'enforcementStatus { state }')
          )
        end

        before do
          group.namespace_settings.update!(dependency_firewall_enabled: true)
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_group, :read_security_policy] do
          let(:skipped_data_path) { %i[group dependency_firewall_activity_summary enforcement_status state] }
        end
      end
    end

    context 'with an additional disabled policy' do
      let_it_be(:disabled_policy) do
        create(:security_policy, :dependency_firewall_policy,
          security_orchestration_policy_configuration: configuration,
          name: 'Disabled Policy', enabled: false, policy_index: 1)
      end

      let_it_be(:disabled_rule) { create(:dependency_firewall_policy_rule, security_policy: disabled_policy) }

      it 'counts only enabled rules as active' do
        post_graphql(summary_query, current_user: current_user)
        summary = graphql_data_at(:group, :dependency_firewall_activity_summary)

        expect(summary['activeRules']).to eq(1)
      end
    end

    context 'when the feature is unavailable (feature flag disabled)' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
      end

      it 'returns a zeroed summary' do
        post_graphql(summary_query, current_user: current_user)

        expect(graphql_data_at(:group, :dependency_firewall_activity_summary)).to eq(
          'blocked' => 0, 'warned' => 0, 'allowed' => 0, 'totalTriggers' => 0,
          'activeRules' => 0, 'blockingRules' => 0, 'warningRules' => 0
        )
      end
    end

    describe 'prevented package stats' do
      let(:prevented_fields) do
        'blocked warned totalTriggers ' \
          'vulnerabilitiesPrevented vulnerabilitiesPreventedBySeverity { severity count } ' \
          'maliciousPackagesPrevented maliciousPackagesWarnedOnly ' \
          'licenseRisksPrevented licenseRisksWarnedOnly'
      end

      let(:null_prevented_stats) do
        {
          'vulnerabilitiesPrevented' => nil,
          'vulnerabilitiesPreventedBySeverity' => nil,
          'maliciousPackagesPrevented' => nil,
          'maliciousPackagesWarnedOnly' => nil,
          'licenseRisksPrevented' => nil,
          'licenseRisksWarnedOnly' => nil
        }
      end

      let(:summary_query) do
        graphql_query_for(
          :group, { full_path: group.full_path },
          query_graphql_field(:dependency_firewall_activity_summary, {}, prevented_fields)
        )
      end

      subject(:summary) do
        post_graphql(summary_query, current_user: current_user)
        graphql_data_at(:group, :dependency_firewall_activity_summary)
      end

      context 'when no summary row exists' do
        before do
          create(:dependency_firewall_prevented_package, project: project,
            identifier: 'pkg:npm/lic-a@1', last_blocked_at: 1.day.ago)
        end

        it 'returns null prevented stats and the other counts' do
          expect(summary).to include(null_prevented_stats)
          expect(summary).to include('blocked' => 3, 'warned' => 2, 'totalTriggers' => 100)
        end
      end

      context 'with a 7-day summary row' do
        before do
          create(:dependency_firewall_namespace_prevented_stat, namespace: group, window_days: 7,
            vulnerabilities_prevented: 5, severity_critical: 2, severity_high: 3,
            malicious_packages_prevented: 4, malicious_packages_warned_only: 1,
            license_risks_prevented: 6, license_risks_warned_only: 2)
        end

        it 'returns the stored numbers and the other counts' do
          expect(summary).to include(
            'vulnerabilitiesPrevented' => 5,
            'vulnerabilitiesPreventedBySeverity' => [
              { 'severity' => 'CRITICAL', 'count' => 2 },
              { 'severity' => 'HIGH', 'count' => 3 }
            ],
            'maliciousPackagesPrevented' => 4,
            'maliciousPackagesWarnedOnly' => 1,
            'licenseRisksPrevented' => 6,
            'licenseRisksWarnedOnly' => 2,
            'blocked' => 3, 'warned' => 2, 'totalTriggers' => 100
          )
        end
      end

      context 'when from is omitted and the instance time zone is not UTC' do
        using RSpec::Parameterized::TableSyntax

        where(:zone, :now) do
          'Asia/Singapore'   | Time.utc(2026, 1, 1, 18, 0) # local date already Jan 2
          'America/New_York' | Time.utc(2026, 1, 2, 2, 0)  # local date still Jan 1
        end

        with_them do
          around do |example|
            travel_to(now) { Time.use_zone(zone) { example.run } }
          end

          before do
            create(:dependency_firewall_namespace_prevented_stat, namespace: group, window_days: 7,
              window_start: now.to_date - 6, malicious_packages_prevented: 4)
          end

          it 'serves the 7-day row for the current UTC date' do
            expect(summary).to include('maliciousPackagesPrevented' => 4)
          end
        end
      end

      context 'with an explicit from' do
        using RSpec::Parameterized::TableSyntax

        let(:now) { Time.utc(2026, 1, 10, 12, 0) }
        let(:summary_query) do
          graphql_query_for(
            :group, { full_path: group.full_path },
            query_graphql_field(:dependency_firewall_activity_summary, { from: (now.to_date - days_before).to_s },
              prevented_fields)
          )
        end

        around do |example|
          travel_to(now) { example.run }
        end

        before do
          create(:dependency_firewall_namespace_prevented_stat, namespace: group, window_days: 7,
            window_start: now.to_date - 6, malicious_packages_prevented: 4)
          create(:dependency_firewall_namespace_prevented_stat, namespace: group, window_days: 30,
            window_start: now.to_date - 29, malicious_packages_prevented: 9)
        end

        where(:days_before, :malicious_packages_prevented) do
          6  | 4
          29 | 9
          13 | nil
        end

        with_them do
          it 'serves the row stored for that window, or null' do
            expect(summary).to include('maliciousPackagesPrevented' => malicious_packages_prevented)
          end
        end
      end

      context 'when the feature is unavailable (feature flag disabled)' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it 'returns a zeroed summary with null prevented stats' do
          expect(summary).to include(null_prevented_stats.merge('blocked' => 0, 'totalTriggers' => 0))
        end
      end
    end

    describe 'enforcementStatus', :freeze_time, :saas_dependency_firewall do
      let_it_be(:changer) { create(:user) }
      let_it_be(:subgroups) { create_list(:group, 3, parent: group) }

      let(:full_path) { group.full_path }
      let(:summary_query) do
        graphql_query_for(
          :group, { full_path: full_path },
          query_graphql_field(:dependency_firewall_activity_summary, {},
            'blocked totalTriggers activeRules enforcementStatus { state reason since changedBy { id } }')
        )
      end

      let(:other_summary_fields) { { 'blocked' => 3, 'totalTriggers' => 100, 'activeRules' => 1 } }

      subject(:summary) do
        post_graphql(summary_query, current_user: current_user)
        graphql_data_at(:group, :dependency_firewall_activity_summary)
      end

      before do
        group.namespace_settings.update!(dependency_firewall_enabled: setting_enabled)
      end

      def queries_for_groups(paths, summary_fields)
        groups = paths.map.with_index do |path, index|
          "g#{index}: group(fullPath: \"#{path}\") { dependencyFirewallActivitySummary { #{summary_fields} } }"
        end

        ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql("query { #{groups.join(' ')} }", current_user: current_user)
        end.log
      end

      def enforcement_period_queries(log)
        log.count { |sql| sql.include?('FROM "dependency_firewall_enforcement_periods"') }
      end

      context 'when the group turned the firewall off after having it on' do
        let(:setting_enabled) { false }
        let(:top_level_group) { group }
        let(:enforcement_status) { summary['enforcementStatus'] }

        it_behaves_like 'a dependency firewall monitoring status of the top-level group'

        context 'with a subgroup' do
          let(:full_path) { subgroups.first.full_path }

          it_behaves_like 'a dependency firewall monitoring status of the top-level group'
        end
      end

      context 'when dependency_firewall_monitor_mode is disabled' do
        let(:setting_enabled) { false }

        before do
          stub_feature_flags(dependency_firewall_monitor_mode: false)
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: changer.id)
        end

        it 'returns null instead of monitoring' do
          expect(summary).to eq(other_summary_fields.merge('enforcementStatus' => nil))
        end
      end

      context 'when the user cannot read security orchestration policies #security' do
        let(:setting_enabled) { false }
        let(:current_user) { create(:user) }

        before do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: changer.id)
        end

        it 'returns the group with a null summary' do
          summary

          expect(graphql_data_at(:group)).to eq('dependencyFirewallActivitySummary' => nil)
        end
      end

      context 'when the dependency firewall is unavailable' do
        let(:setting_enabled) { false }

        before do
          stub_feature_flags(dependency_firewall_access: false)
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: changer.id)
        end

        it 'returns null instead of monitoring and the zeroed summary' do
          expect(summary).to eq('blocked' => 0, 'totalTriggers' => 0, 'activeRules' => 0, 'enforcementStatus' => nil)
        end
      end

      context 'when the user who changed the setting no longer exists' do
        let(:setting_enabled) { false }

        before do
          deleted_user = create(:user)
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: deleted_user.id)
          deleted_user.delete
        end

        it 'returns a null changedBy and the rest of the status', :aggregate_failures do
          status = summary['enforcementStatus']

          expect(status).to include('state' => 'MONITORING', 'reason' => 'TOGGLE_OFF', 'changedBy' => nil)
          expect(Time.zone.parse(status['since'])).to eq(2.days.ago)
        end
      end

      context 'when the group turned the firewall back on' do
        let(:setting_enabled) { true }

        before do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 5.days.ago, ended_at: 1.day.ago, changed_by_id: current_user.id)
          create(:dependency_firewall_enforcement_period, namespace_id: group.id,
            started_at: 1.day.ago, changed_by_id: changer.id)
        end

        it 'returns enforcing with no reason, since then and by whom', :aggregate_failures do
          status = summary['enforcementStatus']

          expect(status).to include('state' => 'ENFORCING', 'reason' => nil,
            'changedBy' => { 'id' => changer.to_global_id.to_s })
          expect(Time.zone.parse(status['since'])).to eq(1.day.ago)
        end

        it 'does not read enforcement periods when enforcementStatus is not selected' do
          expect(enforcement_period_queries(queries_for_groups([group.full_path], 'blocked'))).to eq(0)
        end

        it 'reads the enforcement periods and the changing user once for the top-level group and its subgroups',
          :aggregate_failures do
          log = queries_for_groups([group, *subgroups].map(&:full_path), 'enforcementStatus { changedBy { id } }')

          expect(enforcement_period_queries(log)).to eq(1)
          expect(log.grep(/FROM "users" WHERE "users"\."id" (=|IN \() ?#{changer.id}\b/).size).to eq(1)
        end

        it 'reads the enforcement periods of several top-level groups in one query', :aggregate_failures do
          other_group = create(:group, owners: user)
          other_group.namespace_settings.update!(dependency_firewall_enabled: true)
          create(:dependency_firewall_enforcement_period, namespace_id: other_group.id,
            started_at: 1.day.ago, changed_by_id: changer.id)

          log = queries_for_groups([group, other_group].map(&:full_path), 'enforcementStatus { state }')
          period_queries = log.grep(/FROM "dependency_firewall_enforcement_periods"/)

          expect(period_queries.size).to eq(1)
          expect(period_queries.first[/"namespace_id" IN \(([\d, ]+)\)/, 1].split(', ').map(&:to_i))
            .to contain_exactly(group.id, other_group.id)
        end
      end

      context 'when the setting is off and the group has an open monitoring period' do
        let(:setting_enabled) { false }

        before do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: changer.id)
        end

        it 'does not read enforcement periods when enforcementStatus is not selected' do
          expect(enforcement_period_queries(queries_for_groups([group.full_path], 'blocked'))).to eq(0)
        end
      end

      context 'when the firewall enforces with no recorded period' do
        let(:setting_enabled) { true }

        it 'returns enforcing with null since and changedBy' do
          expect(summary['enforcementStatus'])
            .to eq('state' => 'ENFORCING', 'reason' => nil, 'since' => nil, 'changedBy' => nil)
        end
      end

      context 'when the open period does not match the setting' do
        let(:setting_enabled) { true }

        before do
          create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
            started_at: 2.days.ago, changed_by_id: changer.id)
        end

        it 'returns the state from the setting without the period details' do
          expect(summary['enforcementStatus'])
            .to eq('state' => 'ENFORCING', 'reason' => nil, 'since' => nil, 'changedBy' => nil)
        end
      end

      context 'when the group never turned the firewall on' do
        let(:setting_enabled) { false }

        it 'returns a null enforcementStatus and the other summary fields' do
          expect(summary).to eq(other_summary_fields.merge('enforcementStatus' => nil))
        end
      end
    end
  end
end
