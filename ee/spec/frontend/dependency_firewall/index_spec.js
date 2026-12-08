import { createWrapper } from '@vue/test-utils';
import initDependencyFirewallDashboard from 'ee/dependency_firewall';
import DashboardApp from 'ee/dependency_firewall/components/dashboard_v2_app.vue';

jest.mock('ee/dependency_firewall/components/dashboard_v2_app.vue', () => ({
  name: 'DashboardV2App',
  props: ['fullPath', 'namespaceType', 'newPolicyPath', 'disableNewPolicy', 'packageRulesEnabled'],
  inject: { injectedNamespaceType: { from: 'namespaceType' } },
  render(h) {
    return h('div');
  },
}));

describe('initDependencyFirewallDashboard', () => {
  let wrapper;

  const createEl = (dataset = {}) => {
    const el = document.createElement('div');
    Object.assign(el.dataset, {
      fullPath: 'group/project',
      namespaceType: 'project',
      newPolicyPath: '/group/project/-/security/policies/new',
      disableNewPolicy: 'false',
      packageRulesEnabled: 'true',
      ...dataset,
    });
    document.body.appendChild(el);
    return el;
  };

  const setup = (el) => {
    wrapper = createWrapper(initDependencyFirewallDashboard(el));
  };

  const findDashboard = () => wrapper.findComponent(DashboardApp);

  afterEach(() => {
    document.body.innerHTML = '';
  });

  it('returns null when el is not provided', () => {
    expect(initDependencyFirewallDashboard(null)).toBe(null);
  });

  it('passes the dataset to the dashboard as props', () => {
    setup(createEl());

    expect(findDashboard().props()).toEqual({
      fullPath: 'group/project',
      namespaceType: 'project',
      newPolicyPath: '/group/project/-/security/policies/new',
      disableNewPolicy: false,
      packageRulesEnabled: true,
    });
  });

  it('parses the Boolean data attributes', () => {
    setup(createEl({ disableNewPolicy: 'true', packageRulesEnabled: 'false' }));

    expect(findDashboard().props()).toMatchObject({
      disableNewPolicy: true,
      packageRulesEnabled: false,
    });
  });

  it('provides namespaceType', () => {
    setup(createEl({ namespaceType: 'group' }));

    expect(findDashboard().vm.injectedNamespaceType).toBe('group');
  });
});
