import { shallowMount } from '@vue/test-utils';
import AiCatalogItemView from 'ee/ai/catalog/components/ai_catalog_item_view.vue';
import AiCatalogAgentDetails from 'ee/ai/catalog/components/ai_catalog_agent_details.vue';
import AiCatalogFlowDetails from 'ee/ai/catalog/components/ai_catalog_flow_details.vue';
import AiCatalogSkillDetails from 'ee/ai/catalog/components/ai_catalog_skill_details.vue';
import {
  VERSION_LATEST,
  AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
  AI_CATALOG_TYPE_SKILL,
} from 'ee/ai/catalog/constants';
import { mockAgent, mockFlow, mockThirdPartyFlow } from '../mock_data';

describe('AiCatalogItemView', () => {
  let wrapper;

  const createComponent = ({ props } = {}) => {
    wrapper = shallowMount(AiCatalogItemView, {
      propsData: {
        versionKey: VERSION_LATEST,
        ...props,
      },
    });
  };

  const findAgentDetails = () => wrapper.findComponent(AiCatalogAgentDetails);
  const findFlowDetails = () => wrapper.findComponent(AiCatalogFlowDetails);
  const findSkillDetails = () => wrapper.findComponent(AiCatalogSkillDetails);

  const mockFoundationalAgent = {
    ...mockAgent,
    itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
    foundational: true,
  };

  describe.each`
    itemType                | item                     | shouldRenderAgent | shouldRenderFlow
    ${'agent'}              | ${mockAgent}             | ${true}           | ${false}
    ${'flow'}               | ${mockFlow}              | ${false}          | ${true}
    ${'third-party flow'}   | ${mockThirdPartyFlow}    | ${true}           | ${false}
    ${'foundational agent'} | ${mockFoundationalAgent} | ${true}           | ${false}
  `('when item is a $itemType', ({ item, shouldRenderAgent, shouldRenderFlow }) => {
    beforeEach(() => {
      createComponent({
        props: { item, versionKey: 'latestVersion' },
      });
    });

    it(`${shouldRenderAgent ? 'renders' : 'does not render'} AiCatalogAgentDetails component`, () => {
      if (shouldRenderAgent) {
        expect(findAgentDetails().props('item')).toEqual(item);
      } else {
        expect(findAgentDetails().exists()).toBe(false);
      }
    });

    it(`${shouldRenderFlow ? 'renders' : 'does not render'} AiCatalogFlowDetails component`, () => {
      if (shouldRenderFlow) {
        expect(findFlowDetails().props('item')).toEqual(item);
      } else {
        expect(findFlowDetails().exists()).toBe(false);
      }
    });
  });

  it('renders AiCatalogSkillDetails when item is a skill', () => {
    const item = { ...mockAgent, itemType: AI_CATALOG_TYPE_SKILL };

    createComponent({ props: { item } });

    expect(findSkillDetails().props()).toEqual({ item, versionKey: VERSION_LATEST });
    expect(findAgentDetails().exists()).toBe(false);
  });
});
