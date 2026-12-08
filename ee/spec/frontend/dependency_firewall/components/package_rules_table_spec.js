import { GlEmptyState, GlTable } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import PackageRulesTable from 'ee/dependency_firewall/components/package_rules_table.vue';

const NEW_POLICY_PATH = '/groups/acme/-/security/policies/new?type=dependency_firewall_policy';

const items = [
  {
    id: 'r1:0',
    name: 'left-pad',
    version: '1.3.0',
    reason: 'CVE-2026-0001',
    referenceLink: 'https://example.com/advisories/left-pad',
    policyName: 'Deny known bad versions',
    source: { namespace: { fullPath: 'acme' } },
    sourceRelationship: 'DIRECT',
  },
  {
    id: 'r2:0',
    name: 'lodash',
    version: '4.17.20',
    reason: null,
    referenceLink: null,
    policyName: 'Parent baseline',
    source: { namespace: { fullPath: 'parent' } },
    sourceRelationship: 'INHERITED_ONLY',
  },
];

describe('PackageRulesTable', () => {
  let wrapper;

  const createComponent = ({ props = {}, namespaceType = 'group' } = {}) => {
    wrapper = mountExtended(PackageRulesTable, {
      provide: { namespaceType },
      propsData: { items, newPolicyPath: NEW_POLICY_PATH, ...props },
    });
  };

  const findRows = () => wrapper.findAll('tbody tr');
  const findEmptyState = () => wrapper.findComponent(GlEmptyState);

  describe('with rows', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders one row per entry with its package, version, rule, policy and source', () => {
      const firstRow = findRows().at(0).text();

      expect(findRows()).toHaveLength(2);
      expect(firstRow).toContain('left-pad');
      expect(firstRow).toContain('1.3.0');
      expect(firstRow).toContain('Deny');
      expect(firstRow).toContain('Deny known bad versions');
      expect(firstRow).toContain('This group');
      expect(findRows().at(1).text()).toContain('parent');
    });

    it('marks the package name as the row header', () => {
      expect(findRows().at(0).find('th').text()).toBe('left-pad');
    });

    it('has a screen reader only caption', () => {
      expect(wrapper.find('caption').text()).toBe('Package rules');
      expect(wrapper.find('table').classes()).toContain('[&>caption]:gl-sr-only');
    });

    it('opens the reference link through the external redirect page in a new tab with an accessible label', () => {
      const link = wrapper.findByTestId('package-rule-reference-link');

      expect(wrapper.findAllByTestId('package-rule-reference-link')).toHaveLength(1);
      expect(link.attributes()).toMatchObject({
        href: '/-/external_redirect?url=https%3A%2F%2Fexample.com%2Fadvisories%2Fleft-pad',
        target: '_blank',
        rel: 'noopener noreferrer',
        'aria-label': 'Reference link for left-pad 1.3.0',
      });
    });

    describe('for an entry without a reason', () => {
      it('shows None', () => {
        expect(findRows().at(1).text()).toContain('None');
      });
    });
  });

  describe('in a project', () => {
    beforeEach(() => {
      createComponent({ namespaceType: 'project' });
    });

    it('labels entries defined here as This project', () => {
      expect(findRows().at(0).text()).toContain('This project');
    });
  });

  describe('while loading', () => {
    beforeEach(() => {
      createComponent({ props: { items: [], loading: true } });
    });

    it('marks the table busy instead of showing the empty state', () => {
      expect(wrapper.findComponent(GlTable).attributes('aria-busy')).toBe('true');
      expect(findEmptyState().exists()).toBe(false);
    });
  });

  describe('without entries', () => {
    describe('when the user can edit policies', () => {
      beforeEach(() => {
        createComponent({ props: { items: [], canEditPolicies: true } });
      });

      it('offers a new policy', () => {
        expect(findEmptyState().props()).toMatchObject({
          title: 'Deny a package version',
          primaryButtonText: 'New policy',
          primaryButtonLink: NEW_POLICY_PATH,
        });
      });
    });

    describe('when the user cannot edit policies', () => {
      beforeEach(() => {
        createComponent({ props: { items: [], canEditPolicies: false } });
      });

      it('explains who can add package rules and offers no action', () => {
        expect(findEmptyState().props('description')).toContain(
          'Only users who can manage security policies can add them.',
        );
        expect(findEmptyState().props('primaryButtonText')).toBe('');
      });
    });
  });
});
