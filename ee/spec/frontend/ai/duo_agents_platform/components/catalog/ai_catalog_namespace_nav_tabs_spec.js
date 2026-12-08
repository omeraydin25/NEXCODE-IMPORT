import { GlTab } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AiCatalogNamespaceNavTabs from 'ee/ai/duo_agents_platform/components/catalog/ai_catalog_namespace_nav_tabs.vue';
import {
  AI_CATALOG_NAMESPACE_ROUTE,
  AI_CATALOG_VIEW_IN_SCOPE,
  AI_CATALOG_VIEW_DISCOVER,
} from 'ee/ai/duo_agents_platform/router/constants';

describe('AiCatalogNamespaceNavTabs', () => {
  let wrapper;

  const mockRouter = {
    push: jest.fn(),
  };

  const createComponent = ({
    routeQuery = { view: AI_CATALOG_VIEW_IN_SCOPE },
    isGroupNamespace = false,
  } = {}) => {
    wrapper = shallowMountExtended(AiCatalogNamespaceNavTabs, {
      mocks: {
        $route: {
          name: AI_CATALOG_NAMESPACE_ROUTE,
          query: routeQuery,
        },
        $router: mockRouter,
      },
      provide: {
        isGroupNamespace,
      },
    });
  };

  const findAllTabs = () => wrapper.findAllComponents(GlTab);

  describe('in a project', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the In this project and Discover tabs', () => {
      expect(findAllTabs()).toHaveLength(2);
      expect(findAllTabs().at(0).attributes('title')).toBe('In this project');
      expect(findAllTabs().at(1).attributes('title')).toBe('Discover');
    });

    it('marks the In this project tab as active', () => {
      expect(findAllTabs().at(0).attributes('active')).toBe('true');
      expect(findAllTabs().at(1).attributes('active')).toBeUndefined();
    });
  });

  describe('in a group', () => {
    beforeEach(() => {
      createComponent({ isGroupNamespace: true });
    });

    it('labels the first tab In this group', () => {
      expect(findAllTabs().at(0).attributes('title')).toBe('In this group');
    });
  });

  describe('when on the Discover view', () => {
    beforeEach(() => {
      createComponent({ routeQuery: { view: AI_CATALOG_VIEW_DISCOVER } });
    });

    it('marks the Discover tab as active', () => {
      expect(findAllTabs().at(1).attributes('active')).toBe('true');
    });
  });

  describe('navigation', () => {
    it('navigates to the clicked tab view and preserves query params', () => {
      createComponent({ routeQuery: { view: AI_CATALOG_VIEW_IN_SCOPE, search: 'test' } });

      findAllTabs().at(1).vm.$emit('click');

      expect(mockRouter.push).toHaveBeenCalledWith({
        query: { view: AI_CATALOG_VIEW_DISCOVER, search: 'test' },
      });
    });

    it('does not navigate if already on the same view', () => {
      createComponent();

      findAllTabs().at(0).vm.$emit('click');

      expect(mockRouter.push).not.toHaveBeenCalled();
    });
  });
});
