import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import IntegrationsApp from 'ee/ai/integrations/components/integrations_app.vue';
import AnthropicComplianceCard from 'ee/ai/integrations/components/anthropic_compliance_card.vue';

describe('IntegrationsApp', () => {
  let wrapper;

  const propsData = {
    groupFullPath: 'my-group',
    auditEventsPath: '/groups/my-group/-/automate/governance?tab=agent-artifacts',
    keyPagePath: '/groups/my-group/-/automate/integrations/anthropic-compliance',
    canManage: true,
  };

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(IntegrationsApp, { propsData: { ...propsData, ...props } });
  };

  it('renders the page heading', () => {
    createComponent();

    expect(wrapper.findComponent(PageHeading).props('heading')).toBe('Integrations');
  });

  it('renders the Compliance API card with the group, paths, and permissions', () => {
    createComponent();

    expect(wrapper.findComponent(AnthropicComplianceCard).props()).toEqual({
      groupFullPath: 'my-group',
      auditEventsPath: propsData.auditEventsPath,
      keyPagePath: propsData.keyPagePath,
      canManage: true,
    });
  });
});
