import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AiItemsIndex from 'ee/ai/duo_agents_platform/pages/ai_items_index.vue';
import AiCatalogListHeader from 'ee/ai/catalog/components/ai_catalog_list_header.vue';
import AiCatalogNamespaceNavTabs from 'ee/ai/duo_agents_platform/components/catalog/ai_catalog_namespace_nav_tabs.vue';
import StateNavTabs from 'ee/ai/duo_agents_platform/components/catalog/state_nav_tabs.vue';
import ErrorsAlert from '~/vue_shared/components/errors_alert.vue';
import { AI_CATALOG_TYPE_AGENT, AI_CATALOG_TYPE_SKILL } from 'ee/ai/catalog/constants';

describe('AiItemsIndex', () => {
  let wrapper;

  const createComponent = ({ props = {}, glFeatures = {}, glAbilities = {} } = {}) => {
    wrapper = shallowMountExtended(AiItemsIndex, {
      propsData: { itemType: AI_CATALOG_TYPE_AGENT, ...props },
      provide: { glFeatures, glAbilities },
    });
  };

  const findHeader = () => wrapper.findComponent(AiCatalogListHeader);
  const findErrorsAlert = () => wrapper.findComponent(ErrorsAlert);
  const findStateNavTabs = () => wrapper.findComponent(StateNavTabs);
  const findNamespaceNavTabs = () => wrapper.findComponent(AiCatalogNamespaceNavTabs);

  describe('when aiCatalogUnifiedViews feature flag is disabled', () => {
    beforeEach(() => {
      createComponent({ glAbilities: { adminAiCatalogItem: true, createAiCatalogAgent: true } });
    });

    it('renders the list header for the item type', () => {
      expect(findHeader().props()).toMatchObject({
        heading: 'Agents',
        canAdmin: true,
        canCreate: true,
      });
    });

    it('renders StateNavTabs with the item type', () => {
      expect(findStateNavTabs().props('itemType')).toBe(AI_CATALOG_TYPE_AGENT);
    });

    it('does not render the namespace nav tabs', () => {
      expect(findNamespaceNavTabs().exists()).toBe(false);
    });

    it('shows error alert when StateNavTabs emits an error', async () => {
      findStateNavTabs().vm.$emit('error', {
        title: 'Error title',
        errors: ['Something went wrong'],
      });
      await nextTick();

      expect(findErrorsAlert().props('title')).toBe('Error title');
      expect(findErrorsAlert().props('errors')).toEqual(['Something went wrong']);
    });

    it('shows error alert without a title when StateNavTabs emits an untitled error', async () => {
      findStateNavTabs().vm.$emit('error', { errors: ['Query failed'] });
      await nextTick();

      expect(findErrorsAlert().props('title')).toBe(null);
      expect(findErrorsAlert().props('errors')).toEqual(['Query failed']);
    });

    it('clears errors when error alert is dismissed', async () => {
      findStateNavTabs().vm.$emit('error', { title: 'Error', errors: ['err'] });
      await nextTick();

      findErrorsAlert().vm.$emit('dismiss');
      await nextTick();

      expect(findErrorsAlert().props('errors')).toEqual([]);
      expect(findErrorsAlert().props('title')).toBe(null);
    });
  });

  describe('when aiCatalogUnifiedViews feature flag is enabled', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { aiCatalogUnifiedViews: true } });
    });

    it('renders the namespace nav tabs', () => {
      expect(findNamespaceNavTabs().exists()).toBe(true);
    });

    it('does not render StateNavTabs', () => {
      expect(findStateNavTabs().exists()).toBe(false);
    });
  });

  describe('without an item type', () => {
    const createWithoutItemType = (glAbilities = {}) =>
      createComponent({
        props: { itemType: null },
        glFeatures: { aiCatalogUnifiedViews: true },
        glAbilities,
      });

    it('renders the header with the default heading', () => {
      createWithoutItemType();

      expect(findHeader().props('heading')).toBe(null);
    });

    it.each`
      glAbilities                       | expected
      ${{ createAiCatalogAgent: true }} | ${true}
      ${{ createAiCatalogFlow: true }}  | ${true}
      ${{}}                             | ${false}
    `('passes canCreate=$expected with abilities $glAbilities', ({ glAbilities, expected }) => {
      createWithoutItemType(glAbilities);

      expect(findHeader().props('canCreate')).toBe(expected);
    });
  });

  describe('with skill itemType', () => {
    it('does not allow creating a skill', () => {
      createComponent({ props: { itemType: AI_CATALOG_TYPE_SKILL } });

      expect(findHeader().props('canCreate')).toBe(false);
    });
  });
});
