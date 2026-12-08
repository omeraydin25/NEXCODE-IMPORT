import { within } from '@testing-library/vue';
import { truncate } from '~/lib/utils/text_utility';
import { waitForAssertion } from 'ee_jest/integration/helpers/test_helpers';
import { AI_CATALOG_TYPE_AGENT, AI_CATALOG_TYPE_FLOW } from 'ee/ai/catalog/constants';
import { agentResponse, flowResponse } from 'ee_jest/integration/ai_catalog/handlers';
import { mountAutomateItemWithBreadcrumbs, createApolloProvider } from './test_setup';

// The breadcrumbs cut item names to 25 characters.
const crumbText = (response) => truncate(response.data.aiCatalogItem.name, 25);

describe('AI Catalog item breadcrumbs on the Automate pages', () => {
  let apolloProvider;

  beforeEach(async () => {
    await apolloProvider?.defaultClient?.cache?.reset();
  });

  describe.each`
    itemType                 | routePath      | response
    ${AI_CATALOG_TYPE_AGENT} | ${'/agents/1'} | ${agentResponse}
    ${AI_CATALOG_TYPE_FLOW}  | ${'/flows/1'}  | ${flowResponse}
  `('$itemType show page in a project', ({ itemType, routePath, response }) => {
    beforeEach(() => {
      apolloProvider = createApolloProvider();
      mountAutomateItemWithBreadcrumbs({
        routePath,
        apolloProvider,
        propsData: { itemType },
      });
    });

    it('links the item crumb, named after the item, to the item', async () => {
      await waitForAssertion(() => {
        const crumb = within(document.body).getByRole('link', { name: crumbText(response) });

        expect(crumb.getAttribute('href')).toBe(routePath);
      });
    });
  });
});
