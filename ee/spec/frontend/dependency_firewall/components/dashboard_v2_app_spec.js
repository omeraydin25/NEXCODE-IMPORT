import {
  GlLink,
  GlSkeletonLoader,
  GlCollapsibleListbox,
  GlTab,
  GlTabs,
  GlExperimentBadge,
} from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import { helpPagePath } from '~/helpers/help_page_helper';
import App from 'ee/dependency_firewall/components/dashboard_v2_app.vue';
import groupRuleActivityQuery from 'ee/dependency_firewall/graphql/queries/group_dependency_firewall_rule_activity.query.graphql';
import projectRuleActivityQuery from 'ee/dependency_firewall/graphql/queries/project_dependency_firewall_rule_activity.query.graphql';
import { POLICY_SCOPE_MOCK } from 'ee_jest/security_orchestration/mocks/mock_apollo';

Vue.use(VueApollo);

const GROUP_PATH = 'gitlab-org';
const NEW_POLICY_PATH =
  '/groups/gitlab-org/-/security/policies/new?type=dependency_firewall_policy';

const mockSummary = {
  blocked: 57,
  warned: 4,
  totalTriggers: 2148,
  vulnerabilitiesPrevented: 52,
  vulnerabilitiesPreventedBySeverity: [
    { severity: 'CRITICAL', count: 4, __typename: 'DependencyFirewallSeverityCount' },
    { severity: 'HIGH', count: 12, __typename: 'DependencyFirewallSeverityCount' },
  ],
  maliciousPackagesPrevented: 3,
  maliciousPackagesWarnedOnly: 0,
  licenseRisksPrevented: 2,
  licenseRisksWarnedOnly: 0,
  __typename: 'DependencyFirewallActivitySummary',
};

const groupSource = {
  inherited: true,
  namespace: {
    id: 'gid://gitlab/Group/1',
    fullPath: 'gitlab-org',
    name: 'Gitlab Org',
    securityPolicyProject: null,
    __typename: 'Group',
  },
  __typename: 'GroupSecurityPolicySource',
};

const projectSource = {
  project: {
    id: 'gid://gitlab/Project/1',
    fullPath: 'gitlab-org/df-test',
    name: 'DF Test',
    securityPolicyProject: null,
    __typename: 'Project',
  },
  __typename: 'ProjectSecurityPolicySource',
};

const subgroupSource = {
  ...groupSource,
  inherited: false,
  namespace: {
    ...groupSource.namespace,
    id: 'gid://gitlab/Group/2',
    fullPath: 'gitlab-org/sub',
    name: 'Sub',
  },
};

const policyProject = (id, fullPath) => ({
  id: `gid://gitlab/Project/${id}`,
  fullPath,
  __typename: 'Project',
});

const withPolicyProject = (source, securityPolicyProject) => {
  const key = source.project ? 'project' : 'namespace';
  return { ...source, [key]: { ...source[key], securityPolicyProject } };
};

const buildRule = ({
  id,
  policyName,
  mode = 'ENFORCE',
  enabled = true,
  source = groupSource,
  sourceRelationship = 'DIRECT',
  scope = null,
}) => ({
  id: `gid://gitlab/Security::DependencyFirewallPolicyRule/${id}`,
  policyName,
  mode,
  enabled,
  lastModified: { at: '2020-07-08T10:00:00Z', __typename: 'DependencyFirewallRuleLastModified' },
  source,
  sourceRelationship,
  scope,
  __typename: 'DependencyFirewallRuleActivity',
});

// Two rules of one policy, a direct warn-mode policy, and a disabled policy.
const mockRules = [
  buildRule({ id: 1, policyName: 'Supply chain baseline' }),
  buildRule({ id: 2, policyName: 'Supply chain baseline' }),
  buildRule({ id: 3, policyName: 'Copyleft licenses', mode: 'WARN', source: projectSource }),
  buildRule({ id: 4, policyName: 'Retired policy', enabled: false }),
];

const buildResponse = (summary = mockSummary, typename = 'Group', rules = mockRules) => ({
  data: {
    dependencyFirewall: {
      id: `gid://gitlab/${typename}/1`,
      name: 'Gitlab Org',
      dependencyFirewallActivitySummary: summary,
      dependencyFirewallRuleActivity: rules,
      __typename: typename,
    },
  },
});

describe('DependencyFirewallDashboardApp', () => {
  useFakeDate(2020, 6, 10); // 2020-07-10

  let wrapper;

  const createComponent = ({
    handler,
    namespaceType = 'group',
    disableNewPolicy,
    packageRulesEnabled,
  } = {}) => {
    const isProject = namespaceType === 'project';
    const query = isProject ? projectRuleActivityQuery : groupRuleActivityQuery;
    const requestHandler =
      handler ||
      jest.fn().mockResolvedValue(buildResponse(mockSummary, isProject ? 'Project' : 'Group'));
    wrapper = mountExtended(App, {
      apolloProvider: createMockApollo([[query, requestHandler]]),
      provide: { namespaceType },
      propsData: {
        fullPath: GROUP_PATH,
        namespaceType,
        newPolicyPath: NEW_POLICY_PATH,
        disableNewPolicy,
        packageRulesEnabled,
      },
    });
  };

  const findTable = () => wrapper.findComponentByTestId('dependency-firewall-policies-table');
  const findRows = () => findTable().findAll('tbody tr');
  const findAppliesTo = (index) => findRows().at(index).findAll('td').at(2);
  const findPolicyProjectHelp = (index) =>
    findRows().at(index).find('[data-testid="policy-project-help"]');
  const findDescendantScopeHelp = (index) =>
    findRows().at(index).find('[data-testid="descendant-scope-help"]');
  const findNewPolicyButton = () => wrapper.findByTestId('new-policy-button');
  const findSkeletonLoaders = () => wrapper.findAllComponents(GlSkeletonLoader);
  const findBanner = () => wrapper.findComponentByTestId('ga-billing-alert');
  const findErrorAlert = () => wrapper.findByTestId('error-alert');
  const findTimeWindowListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findMetricCard = (key) => wrapper.findByTestId(`metric-card-${key}`);
  const findMetricBreakdown = (key) => wrapper.findByTestId(`metric-breakdown-${key}`);
  const findActivePoliciesCount = () => wrapper.findByTestId('active-policies-count');

  it('shows skeleton loaders while the query is in flight', () => {
    createComponent();

    expect(findSkeletonLoaders().length).toBeGreaterThan(0);
  });

  describe('once loaded', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('hides the skeleton loaders', () => {
      expect(findSkeletonLoaders()).toHaveLength(0);
    });

    it('marks the feature as beta with the Pajamas experiment badge', () => {
      const badge = wrapper.findComponent(GlExperimentBadge);

      expect(badge.props('type')).toBe('beta');
      expect(badge.text()).toContain('Beta');
    });

    it('shows the supply-chain subtitle with the namespace name interpolated', () => {
      expect(wrapper.text()).toContain(
        'Every package entering gitlab-org is evaluated against the policies in effect for its group.',
      );
    });

    it('links the new policy button to the namespace-scoped policy path', () => {
      expect(findNewPolicyButton().attributes('href')).toBe(NEW_POLICY_PATH);
    });
  });

  describe('when the user cannot create or modify policies', () => {
    beforeEach(async () => {
      createComponent({ disableNewPolicy: true });
      await waitForPromises();
    });

    it('hides the new policy button', () => {
      expect(findNewPolicyButton().exists()).toBe(false);
    });
  });

  describe('metric cards', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders a card with title and value for each metric from the GraphQL response', () => {
      expect(findMetricCard('packageEvaluations').text()).toContain('Package evaluations');
      expect(findMetricCard('packageEvaluations').text()).toContain('2,148');

      expect(findMetricCard('vulnerabilitiesPrevented').text()).toContain(
        'Vulnerabilities prevented',
      );
      expect(findMetricCard('vulnerabilitiesPrevented').text()).toContain('52');

      expect(findMetricCard('maliciousPackagesPrevented').text()).toContain(
        'Malicious packages prevented',
      );
      expect(findMetricCard('maliciousPackagesPrevented').text()).toContain('3');

      expect(findMetricCard('licenseRisksPrevented').text()).toContain('License risks prevented');
      expect(findMetricCard('licenseRisksPrevented').text()).toContain('2');
    });

    it('renders the breakdown items for the package evaluations card', () => {
      expect(findMetricBreakdown('blocked').text()).toContain('57');
      expect(findMetricBreakdown('blocked').text()).toContain('Blocked');
      expect(findMetricBreakdown('warned').text()).toContain('4');
      expect(findMetricBreakdown('warned').text()).toContain('Warned');
    });

    it('renders the severity breakdown returned by the query, lowercased for the label lookup', () => {
      expect(findMetricBreakdown('critical').text()).toContain('4');
      expect(findMetricBreakdown('critical').text()).toContain('Critical');
      expect(findMetricBreakdown('high').text()).toContain('12');
      expect(findMetricBreakdown('high').text()).toContain('High');
    });
  });

  describe('with other severities and large counts', () => {
    beforeEach(async () => {
      const summary = {
        ...mockSummary,
        blocked: 1234,
        vulnerabilitiesPreventedBySeverity: [
          { severity: 'MEDIUM', count: 3, __typename: 'DependencyFirewallSeverityCount' },
        ],
      };
      createComponent({ handler: jest.fn().mockResolvedValue(buildResponse(summary)) });
      await waitForPromises();
    });

    it('shows only Critical and High, defaulting missing ones to 0', () => {
      expect(findMetricBreakdown('critical').text()).toContain('0');
      expect(findMetricBreakdown('high').text()).toContain('0');
      expect(findMetricBreakdown('medium').exists()).toBe(false);
    });

    it('formats breakdown counts with thousands separators', () => {
      expect(findMetricBreakdown('blocked').text()).toContain('1,234');
    });
  });

  describe('at project level', () => {
    beforeEach(async () => {
      createComponent({ namespaceType: 'project' });
      await waitForPromises();
    });

    it('shows the project-scoped subtitle', () => {
      expect(wrapper.text()).toContain(
        'Every package entering gitlab-org is evaluated against the policies in effect for its project.',
      );
    });

    it('queries the project-level GraphQL field and renders its metrics', () => {
      expect(findMetricCard('vulnerabilitiesPrevented').text()).toContain('52');
    });
  });

  describe('active policies table', () => {
    const findRow = (index) => findRows().at(index);

    beforeEach(async () => {
      createComponent({ namespaceType: 'project' });
      await waitForPromises();
    });

    it('renders the column headers', () => {
      const headers = findTable()
        .findAll('th')
        .wrappers.map((th) => th.text());

      expect(headers).toEqual(['Policy Name', 'Source', 'Applies to', 'Mode', 'Last Updated']);
    });

    it('shows one row per enabled policy, merging its rules', () => {
      expect(findActivePoliciesCount().text()).toBe('2');
      expect(findRows()).toHaveLength(2);
      expect(findTable().text()).not.toContain('Retired policy');
    });

    it('links an inherited policy to the group it comes from', () => {
      expect(findRow(0).text()).toContain('Supply chain baseline');
      expect(findRow(0).text()).toContain('Inherited from Gitlab Org');
      expect(findRow(0).findComponent(GlLink).attributes('href')).toMatch(
        /\/groups\/gitlab-org\/-\/security\/policies$/,
      );
      expect(findRow(0).text()).toContain('Blocking');
    });

    it('labels a policy defined on the project', () => {
      expect(findRow(1).text()).toContain('Copyleft licenses');
      expect(findRow(1).text()).toContain('This project');
      expect(findRow(1).text()).toContain('Warning');
    });

    it('renders the scope and last updated time for each policy', () => {
      expect(wrapper.findAllByTestId('default-text').wrappers.map((w) => w.text())).toEqual([
        'This project',
        'This project',
      ]);
      expect(wrapper.findAllComponents(TimeAgoTooltip)).toHaveLength(2);
    });

    it('shows no security policy project icon when the source has none', () => {
      expect(findRow(0).text()).toContain('Inherited from Gitlab Org');
      expect(findRow(1).text()).toContain('This project');
      expect(wrapper.findByTestId('policy-project-help').exists()).toBe(false);
    });

    it('shows no descendant scope help for inherited and project policies', () => {
      expect(wrapper.findByTestId('descendant-scope-help').exists()).toBe(false);
    });
  });

  describe('active policies table with security policy projects', () => {
    beforeEach(async () => {
      const rules = [
        buildRule({
          id: 1,
          policyName: 'Inherited policy',
          source: withPolicyProject(groupSource, policyProject(11, 'gitlab-org/policies')),
        }),
        buildRule({
          id: 2,
          policyName: 'Project policy',
          source: withPolicyProject(
            projectSource,
            policyProject(12, 'gitlab-org/df-test-policies'),
          ),
        }),
      ];
      createComponent({
        namespaceType: 'project',
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Project', rules)),
      });
      await waitForPromises();
    });

    it.each`
      row  | source                         | label
      ${0} | ${'Inherited from Gitlab Org'} | ${'Security policy project: gitlab-org/policies'}
      ${1} | ${'This project'}              | ${'Security policy project: gitlab-org/df-test-policies'}
    `('names the security policy project of a "$source" policy', ({ row, source, label }) => {
      expect(findRows().at(row).text()).toContain(source);
      expect(findPolicyProjectHelp(row).attributes('title')).toBe(label);
      expect(findPolicyProjectHelp(row).attributes('aria-label')).toBe(label);
    });
  });

  describe('active policies table at group level', () => {
    const findRow = (index) => findRows().at(index);

    beforeEach(async () => {
      const rules = [
        buildRule({
          id: 1,
          policyName: 'Project policy',
          source: withPolicyProject(
            projectSource,
            policyProject(11, 'gitlab-org/df-test-policies'),
          ),
          sourceRelationship: 'DESCENDANT',
        }),
        buildRule({
          id: 2,
          policyName: 'Subgroup policy',
          source: withPolicyProject(subgroupSource, policyProject(12, 'gitlab-org/sub-policies')),
          sourceRelationship: 'DESCENDANT',
          scope: POLICY_SCOPE_MOCK.policyScope,
        }),
        buildRule({
          id: 3,
          policyName: 'Group policy',
          source: withPolicyProject(
            { ...groupSource, inherited: false },
            policyProject(13, 'gitlab-org/policies'),
          ),
        }),
        buildRule({
          id: 4,
          policyName: 'Descendant policy without source',
          source: null,
          sourceRelationship: 'DESCENDANT',
        }),
      ];
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Group', rules)),
      });
      await waitForPromises();
    });

    it('labels a policy defined in a descendant project with its path', () => {
      expect(findRow(0).text()).toContain('Defined in gitlab-org/df-test');
      expect(findRow(0).findComponent(GlLink).attributes('href')).toMatch(
        /\/gitlab-org\/df-test\/-\/security\/policies$/,
      );
    });

    it('labels a policy defined in a descendant subgroup with its path', () => {
      expect(findRow(1).text()).toContain('Defined in gitlab-org/sub');
      expect(findRow(1).findComponent(GlLink).attributes('href')).toMatch(
        /\/groups\/gitlab-org\/sub\/-\/security\/policies$/,
      );
    });

    it('labels a policy defined on the group itself', () => {
      expect(findRow(2).text()).toContain('This group');
    });

    it.each`
      row  | source                             | label
      ${0} | ${'Defined in gitlab-org/df-test'} | ${'Security policy project: gitlab-org/df-test-policies'}
      ${1} | ${'Defined in gitlab-org/sub'}     | ${'Security policy project: gitlab-org/sub-policies'}
      ${2} | ${'This group'}                    | ${'Security policy project: gitlab-org/policies'}
    `('names the security policy project of a "$source" policy', ({ row, source, label }) => {
      expect(findRow(row).text()).toContain(source);
      expect(findPolicyProjectHelp(row).attributes('title')).toBe(label);
      expect(findPolicyProjectHelp(row).attributes('aria-label')).toBe(label);
    });

    it('scopes a default-scope descendant project policy to that project', () => {
      expect(findAppliesTo(0).text()).toBe('DF Test');
      expect(findDescendantScopeHelp(0).attributes('title')).toBe(
        "Only gitlab-org/df-test. It doesn't apply to the rest of Gitlab Org.",
      );
    });

    it('scopes a default-scope descendant subgroup policy to that subgroup', () => {
      expect(findAppliesTo(1).text()).toBe('All projects in Sub');
      expect(findAppliesTo(1).text()).not.toContain('Default mode');
      expect(findDescendantScopeHelp(1).attributes('title')).toBe(
        "Only projects in gitlab-org/sub. It doesn't apply to the rest of Gitlab Org.",
      );
    });

    it('keeps the default scope label for a policy defined on the group itself', () => {
      expect(findAppliesTo(2).text()).toContain('Default mode');
      expect(findDescendantScopeHelp(2).exists()).toBe(false);
    });

    it('labels a descendant policy without a source as defined below the group', () => {
      expect(findRows().at(3).text()).toContain('Defined in a subgroup or project');
      expect(findPolicyProjectHelp(3).exists()).toBe(false);
      expect(findAppliesTo(3).text()).toContain('Default mode');
      expect(findDescendantScopeHelp(3).exists()).toBe(false);
    });
  });

  describe.each([
    [
      'included projects',
      {
        includingProjects: {
          nodes: [
            {
              id: 'gid://gitlab/Project/31',
              name: 'Included',
              fullPath: 'gitlab-org/sub/included',
              __typename: 'Project',
            },
          ],
        },
      },
      '1 project: Included',
    ],
    [
      'included groups',
      {
        includingGroups: {
          nodes: [
            {
              id: 'gid://gitlab/Group/33',
              name: 'Team',
              fullPath: 'gitlab-org/sub/team',
              __typename: 'Group',
            },
          ],
        },
      },
      'All projects in linked groups (1 group)',
    ],
  ])('when a descendant policy is scoped to %s', (_scopeType, scope, appliesTo) => {
    beforeEach(async () => {
      const rules = [
        buildRule({
          id: 1,
          policyName: 'Scoped subgroup policy',
          source: subgroupSource,
          sourceRelationship: 'DESCENDANT',
          scope: { ...POLICY_SCOPE_MOCK.policyScope, ...scope },
        }),
      ];
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Group', rules)),
      });
      await waitForPromises();
    });

    it('shows the policy scope instead of the subgroup', () => {
      expect(findAppliesTo(0).text()).toContain(appliesTo);
      expect(findAppliesTo(0).text()).not.toContain('All projects in Sub');
      expect(findDescendantScopeHelp(0).exists()).toBe(false);
    });
  });

  describe.each`
    sourceType   | source
    ${'project'} | ${{ ...projectSource, project: null }}
    ${'group'}   | ${{ ...groupSource, inherited: false, namespace: null }}
  `('when the descendant $sourceType is not readable', ({ source }) => {
    beforeEach(async () => {
      const rules = [
        buildRule({ id: 1, policyName: 'Hidden policy', source, sourceRelationship: 'DESCENDANT' }),
      ];
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Group', rules)),
      });
      await waitForPromises();
    });

    it('labels the policy as defined below the group without a link', () => {
      expect(findRows().at(0).text()).toContain('Defined in a subgroup or project');
      expect(findRows().at(0).findComponent(GlLink).exists()).toBe(false);
    });

    it('shows no security policy project icon', () => {
      expect(wrapper.findByTestId('policy-project-help').exists()).toBe(false);
    });
  });

  describe('when there are no policies', () => {
    beforeEach(async () => {
      createComponent({
        namespaceType: 'project',
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Project', [])),
      });
      await waitForPromises();
    });

    it('renders the empty state', () => {
      expect(findTable().text()).toContain('No active dependency firewall policies');
    });
  });

  describe('when policy names contain slashes', () => {
    const teamSource = {
      ...groupSource,
      namespace: {
        ...groupSource.namespace,
        id: 'gid://gitlab/Group/2',
        fullPath: 'gitlab-org/team',
      },
    };

    beforeEach(async () => {
      const rules = [
        buildRule({ id: 1, policyName: 'team/baseline' }),
        buildRule({ id: 2, policyName: 'baseline', source: teamSource }),
      ];
      createComponent({
        namespaceType: 'project',
        handler: jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Project', rules)),
      });
      await waitForPromises();
    });

    it('keeps policies apart when source path and name would join to the same string', () => {
      expect(findRows()).toHaveLength(2);
    });
  });

  describe('when the prevented fields are null', () => {
    beforeEach(async () => {
      const summary = {
        ...mockSummary,
        vulnerabilitiesPrevented: null,
        vulnerabilitiesPreventedBySeverity: null,
        maliciousPackagesPrevented: null,
        maliciousPackagesWarnedOnly: null,
        licenseRisksPrevented: null,
        licenseRisksWarnedOnly: null,
      };
      createComponent({
        namespaceType: 'project',
        handler: jest.fn().mockResolvedValue(buildResponse(summary, 'Project')),
      });
      await waitForPromises();
    });

    it('renders them as 0, with 0 Critical and 0 High', () => {
      expect(findErrorAlert().exists()).toBe(false);
      expect(findMetricCard('vulnerabilitiesPrevented').text()).toContain('0');
      expect(findMetricCard('maliciousPackagesPrevented').text()).toContain('0');
      expect(findMetricCard('licenseRisksPrevented').text()).toContain('0');
      expect(findMetricBreakdown('critical').text()).toContain('0 Critical');
      expect(findMetricBreakdown('high').text()).toContain('0 High');
      expect(findMetricCard('packageEvaluations').text()).toContain('2,148');
    });
  });

  describe('when the query fails', () => {
    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockRejectedValue(new Error('boom')) });
      await waitForPromises();
    });

    it('shows an error alert', () => {
      expect(findErrorAlert().exists()).toBe(true);
    });
  });

  describe('when the query fails then a window change triggers a successful refetch', () => {
    beforeEach(async () => {
      const handler = jest
        .fn()
        .mockRejectedValueOnce(new Error('boom'))
        .mockResolvedValue(buildResponse());
      createComponent({ handler });
      await waitForPromises();
    });

    it('clears the error alert', async () => {
      expect(findErrorAlert().exists()).toBe(true);

      // Default window is 30 days, so re-selecting the same value wouldn't change the
      // query variables (and wouldn't trigger a refetch) — pick a different value.
      findTimeWindowListbox().vm.$emit('select', 7);
      await waitForPromises();

      expect(findErrorAlert().exists()).toBe(false);
    });
  });

  describe('GitLab credits banner', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a non-dismissible warning banner about credits at GA', () => {
      expect(findBanner().props('variant')).toBe('warning');
      expect(findBanner().props('dismissible')).toBe(false);
      expect(findBanner().props('title')).toBe('Charges may be incurred at the end of beta');
      expect(findBanner().text()).toContain('free during the beta period');
      expect(findBanner().findComponent(GlLink).text()).toBe('GitLab Credits');
    });

    it('links to the GitLab credits documentation', () => {
      expect(findBanner().findComponent(GlLink).attributes('href')).toBe(
        helpPagePath('subscriptions/gitlab_credits'),
      );
    });
  });

  describe('time window', () => {
    it('labels the dropdown with a screen-reader-only "Time period" label', () => {
      createComponent();

      const labelledBy = findTimeWindowListbox().props('toggleAriaLabelledBy');
      const label = wrapper.find(`#${labelledBy}`);

      expect(label.classes()).toContain('gl-sr-only');
      expect(label.text()).toBe('Time period');
    });

    it('defaults to the last 30 days when querying', () => {
      const handler = jest.fn().mockResolvedValue(buildResponse());
      createComponent({ handler });

      expect(handler).toHaveBeenCalledWith({
        fullPath: GROUP_PATH,
        from: '2020-06-11',
        includeAttributeScopes: false,
        includePackageRules: false,
      });
    });

    it('refetches with 2020-07-04 when "Last 7 days" is selected', async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse());
      createComponent({ handler });
      await waitForPromises();

      findTimeWindowListbox().vm.$emit('select', 7);
      await waitForPromises();

      expect(handler).toHaveBeenLastCalledWith({
        fullPath: GROUP_PATH,
        from: '2020-07-04',
        includeAttributeScopes: false,
        includePackageRules: false,
      });
    });

    it('refetches with 2020-06-11 when returning to "Last 30 days" from a different window', async () => {
      // 30 days is the default, so selecting it from the initial mount wouldn't change the
      // query variables and wouldn't trigger a refetch — select 7 first to force a real change.
      const handler = jest.fn().mockResolvedValue(buildResponse());
      createComponent({ handler });
      await waitForPromises();

      findTimeWindowListbox().vm.$emit('select', 7);
      await waitForPromises();
      findTimeWindowListbox().vm.$emit('select', 30);
      await waitForPromises();

      expect(handler).toHaveBeenLastCalledWith({
        fullPath: GROUP_PATH,
        from: '2020-06-11',
        includeAttributeScopes: false,
        includePackageRules: false,
      });
    });
  });

  describe('package rules tab', () => {
    const entry = (name, version) => ({
      name,
      version,
      reason: null,
      referenceLink: null,
      __typename: 'DependencyFirewallPackageVersionEntry',
    });

    const withEntries = (rule, packageVersionEntries) => ({ ...rule, packageVersionEntries });

    const packageRules = [
      withEntries(buildRule({ id: 1, policyName: 'Supply chain baseline' }), [
        entry('lodash', '4.17.20'),
        entry('left-pad', '1.3.0'),
      ]),
      withEntries(buildRule({ id: 2, policyName: 'Supply chain baseline' }), null),
      withEntries(
        buildRule({
          id: 3,
          policyName: 'Copyleft licenses',
          source: projectSource,
          sourceRelationship: 'DESCENDANT',
        }),
        null,
      ),
      withEntries(buildRule({ id: 4, policyName: 'Retired policy', enabled: false }), [
        entry('faker', '6.6.6'),
      ]),
    ];

    const findTabs = () => wrapper.findByTestId('dashboard-tabs');
    const findPackageRulesTable = () =>
      wrapper.findComponentByTestId('dependency-firewall-package-rules-table');

    describe('when package rules are enabled', () => {
      let handler;

      beforeEach(async () => {
        handler = jest.fn().mockResolvedValue(buildResponse(mockSummary, 'Group', packageRules));
        createComponent({ handler, packageRulesEnabled: true });
        await waitForPromises();
      });

      it('requests the package rule fields', () => {
        expect(handler).toHaveBeenCalledWith(
          expect.objectContaining({ includePackageRules: true }),
        );
      });

      it('syncs the active tab with the tab query parameter', () => {
        expect(wrapper.findComponent(GlTabs).props()).toMatchObject({
          syncActiveTabWithQueryParams: true,
          queryParamName: 'tab',
        });
        expect(
          wrapper.findAllComponents(GlTab).wrappers.map((tab) => tab.props('queryParamValue')),
        ).toEqual(['policies', 'rules']);
      });

      it('shows the policy and package rule counts in the tab titles', () => {
        expect(wrapper.findByTestId('policies-tab-count').text()).toBe('2');
        expect(wrapper.findByTestId('package-rules-tab-count').text()).toBe('2');
      });

      it('names the current group in the scope of a descendant policy', () => {
        expect(wrapper.findByTestId('descendant-scope-help').attributes('title')).toBe(
          "Only gitlab-org/df-test. It doesn't apply to the rest of Gitlab Org.",
        );
      });

      it('does not render the package rules table until its tab is opened', () => {
        expect(findPackageRulesTable().exists()).toBe(false);
      });

      describe('when the package rules tab is opened', () => {
        beforeEach(async () => {
          await wrapper.findByRole('tab', { name: /Package rules/ }).trigger('click');
        });

        it('lists the entries of enabled policies in the package rules table', () => {
          const rows = findPackageRulesTable().findAll('tbody tr');

          expect(rows).toHaveLength(2);
          expect(rows.at(0).text()).toContain('left-pad');
          expect(rows.at(1).text()).toContain('lodash');
        });
      });
    });

    describe('when package rules are disabled', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('shows the policies table without tabs', () => {
        expect(findTabs().exists()).toBe(false);
        expect(findTable().exists()).toBe(true);
      });
    });
  });
});
