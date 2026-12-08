import waitForPromises from 'helpers/wait_for_promises';
import AiCatalogItemShow from 'ee/ai/catalog/pages/ai_catalog_item_show.vue';
import createAiCatalogItemConsumerMutation from 'ee/ai/catalog/graphql/mutations/create_ai_catalog_item_consumer.mutation.graphql';
import deleteAiCatalogItemConsumerMutation from 'ee/ai/catalog/graphql/mutations/delete_ai_catalog_item_consumer.mutation.graphql';
import aiCatalogAgentQuery from 'ee/ai/catalog/graphql/queries/ai_catalog_agent.query.graphql';
import aiCatalogFlowQuery from 'ee/ai/catalog/graphql/queries/ai_catalog_flow.query.graphql';
import aiCatalogProjectConsumerQuery from 'ee/ai/catalog/graphql/queries/ai_catalog_project_consumer.query.graphql';
import {
  mockVersionProp,
  mockAiCatalogAgentResponse,
  mockAiCatalogFlowResponse,
  mockAiCatalogItemConsumerCreateSuccessProjectResponse,
  mockAiCatalogItemConsumerDeleteResponse,
} from '../mock_data';
import {
  createIntegrationWrapper,
  expectActions,
  ACTION_STATE,
  clickDisableAndConfirm,
  clickEnableButton,
  submitEnableModal,
  GROUP_PROVIDE,
  PROJECT_PROVIDE,
  ROUTE_PRESETS,
} from './helpers';
import { createAgentWithPermissions, createFlowWithPermissions } from './mock_data_factories';

jest.mock('~/lib/utils/common_utils', () => ({
  ...jest.requireActual('~/lib/utils/common_utils'),
  isLoggedIn: jest.fn().mockReturnValue(true),
}));

const ITEM_TYPES = [
  {
    label: 'Agent',
    createItem: createAgentWithPermissions,
    itemQuery: aiCatalogAgentQuery,
    itemResponse: mockAiCatalogAgentResponse,
    route: ROUTE_PRESETS.agentShow,
    groupItemPath: '/groups/group-1/-/automate/agents/1',
    disclaimer: 'This agent will be available in all current and future projects in this group.',
  },
  {
    label: 'Flow',
    createItem: createFlowWithPermissions,
    itemQuery: aiCatalogFlowQuery,
    itemResponse: mockAiCatalogFlowResponse,
    route: ROUTE_PRESETS.flowShow,
    groupItemPath: '/groups/group-1/-/automate/flows/4',
    disclaimer: 'This flow will be available in all current and future projects in this group.',
  },
];

describe.each(ITEM_TYPES)(
  '$label — group inherited enablement integration',
  ({ label, createItem, itemQuery, itemResponse, route, groupItemPath, disclaimer }) => {
    const withGroupConsumerKind = (item, consumerKind) => ({
      ...item,
      configurationForGroup: { ...item.configurationForGroup, consumerKind },
    });

    const createInheritedItem = (options = {}) =>
      withGroupConsumerKind(
        createItem({ adminAiCatalogItem: false, withProjectConfig: false, ...options }),
        'INHERITANCE',
      );

    const mountShowPage = async ({
      item,
      provide = GROUP_PROVIDE,
      glFeatures = { aiCatalogGroupInheritedConsumers: true },
      glAbilities = { adminAiCatalogItemConsumer: true },
      consumerForItem = null,
      apolloHandlers = [],
    }) => {
      const consumerForItemHandler = jest.fn().mockResolvedValue({
        data: {
          project: { id: 'gid://gitlab/Project/1', aiCatalogItemConsumerForItem: consumerForItem },
        },
      });

      const { wrapper, apolloProvider, toast } = await createIntegrationWrapper(AiCatalogItemShow, {
        provide: { ...provide, glFeatures, glAbilities },
        props: {
          aiCatalogItem: item,
          version: { ...mockVersionProp, setActiveVersionKey: jest.fn() },
        },
        apolloHandlers: [
          [itemQuery, jest.fn().mockResolvedValue(itemResponse)],
          [aiCatalogProjectConsumerQuery, consumerForItemHandler],
          ...apolloHandlers,
        ],
        route,
      });

      // Apollo only refetches queries that have active subscribers
      apolloProvider.defaultClient.watchQuery({ query: itemQuery }).subscribe();
      await waitForPromises();

      return { wrapper, toast, consumerForItemHandler };
    };

    describe('in a top-level group with the feature flag enabled', () => {
      describe('when the item is not enabled in the group', () => {
        const item = createItem({
          adminAiCatalogItem: false,
          withProjectConfig: false,
          withGroupConfig: false,
        });

        it('shows the "Enable for all projects" action and no disable action', async () => {
          const { wrapper } = await mountShowPage({ item });

          expectActions(wrapper, {
            'enable-button': ACTION_STATE.VISIBLE,
            'disable-button': ACTION_STATE.HIDDEN,
          });
          expect(wrapper.findByTestId('enable-button').text()).toBe('Enable for all projects');
        });

        it('shows a disclaimer that the item will be available in all projects', async () => {
          const { wrapper } = await mountShowPage({ item });

          await clickEnableButton(wrapper);

          expect(document.body.textContent).toContain(disclaimer);
        });

        it('enables the item for all projects through an inherited group configuration', async () => {
          const createHandler = jest
            .fn()
            .mockResolvedValue(mockAiCatalogItemConsumerCreateSuccessProjectResponse);
          const { wrapper, toast } = await mountShowPage({
            item,
            apolloHandlers: [[createAiCatalogItemConsumerMutation, createHandler]],
          });

          await clickEnableButton(wrapper);
          await submitEnableModal();
          await waitForPromises();

          expect(createHandler).toHaveBeenCalledWith({
            input: expect.objectContaining({
              itemId: item.id,
              target: { groupId: 'gid://gitlab/Group/1' },
              consumerKind: 'INHERITANCE',
              replaceExistingDirectConfigurations: true,
            }),
          });
          expect(toast.show).toHaveBeenCalledWith('Enabled for all projects.');
        });

        it('disables the enable action for users who cannot manage consumers', async () => {
          const { wrapper } = await mountShowPage({ item, glAbilities: {} });

          expectActions(wrapper, { 'enable-button': ACTION_STATE.DISABLED });
          expect(wrapper.findByTestId('enable-button-wrapper').attributes('title')).toBe(
            'Contact maintainer to enable',
          );
        });
      });

      describe('when the item is directly enabled in the group', () => {
        it('still offers to enable it for all projects', async () => {
          const item = withGroupConsumerKind(
            createItem({ adminAiCatalogItem: false, withProjectConfig: false }),
            'DIRECT',
          );
          const { wrapper } = await mountShowPage({ item });

          expectActions(wrapper, {
            'enable-button': ACTION_STATE.VISIBLE,
            'disable-button': ACTION_STATE.HIDDEN,
          });
        });
      });

      describe('when the item is enabled for all projects', () => {
        const item = createInheritedItem();

        it('shows the "Disable for all projects" action instead of the enable action', async () => {
          const { wrapper } = await mountShowPage({ item });

          expectActions(wrapper, {
            'enable-button': ACTION_STATE.HIDDEN,
            'disable-button': ACTION_STATE.VISIBLE,
          });
          expect(wrapper.findByTestId('disable-button').text()).toBe('Disable for all projects');
        });

        it('disables the item for all projects by deleting the group configuration', async () => {
          const deleteHandler = jest
            .fn()
            .mockResolvedValue(mockAiCatalogItemConsumerDeleteResponse);
          const { wrapper, toast } = await mountShowPage({
            item,
            apolloHandlers: [[deleteAiCatalogItemConsumerMutation, deleteHandler]],
          });

          await clickDisableAndConfirm(wrapper);
          await waitForPromises();

          expect(deleteHandler).toHaveBeenCalledWith({ id: item.configurationForGroup.id });
          expect(toast.show).toHaveBeenCalledWith(`${label} disabled in this group.`);
        });

        it('disables the disable action for users who cannot manage consumers', async () => {
          const { wrapper } = await mountShowPage({ item, glAbilities: {} });

          expectActions(wrapper, { 'disable-button': ACTION_STATE.DISABLED });
          expect(wrapper.findByTestId('disable-button-wrapper').attributes('title')).toBe(
            'Contact maintainer to disable',
          );
        });
      });
    });

    describe('in a group with the feature flag disabled', () => {
      it('does not offer to enable the item for all projects', async () => {
        const item = createItem({
          adminAiCatalogItem: false,
          withProjectConfig: false,
          withGroupConfig: false,
        });
        const { wrapper } = await mountShowPage({ item, glFeatures: {} });

        expectActions(wrapper, {
          'enable-button': ACTION_STATE.HIDDEN,
          'disable-button': ACTION_STATE.HIDDEN,
        });
      });
    });

    describe('in a project of a group where the item is enabled for all projects', () => {
      const findBadge = (wrapper) => wrapper.find('[aria-label="Enabled by Group 1"]');

      const inheritedConsumer = ({ canAdminGroupConsumer = true } = {}) => {
        const { id, group } = createInheritedItem().configurationForGroup;

        return {
          id,
          consumerKind: 'INHERITANCE',
          group: { id: group.id, fullName: group.fullName, webPath: group.webPath },
          userPermissions: { adminAiCatalogItemConsumer: canAdminGroupConsumer },
        };
      };

      it('shows an "Enabled by" badge linking to the group, and no enable or disable action', async () => {
        const { wrapper, consumerForItemHandler } = await mountShowPage({
          item: createInheritedItem(),
          provide: PROJECT_PROVIDE,
          consumerForItem: inheritedConsumer(),
        });

        expect(consumerForItemHandler).toHaveBeenCalledWith({
          itemId: createInheritedItem().id,
          fullPath: PROJECT_PROVIDE.projectPath,
        });

        expectActions(wrapper, {
          'enable-button': ACTION_STATE.HIDDEN,
          'disable-button': ACTION_STATE.HIDDEN,
        });
        expect(findBadge(wrapper).exists()).toBe(true);
        expect(findBadge(wrapper).attributes('href')).toBe(groupItemPath);
      });

      it('does not link the badge for users who cannot manage the group configuration', async () => {
        const { wrapper } = await mountShowPage({
          item: createInheritedItem(),
          provide: PROJECT_PROVIDE,
          consumerForItem: inheritedConsumer({ canAdminGroupConsumer: false }),
        });

        expect(findBadge(wrapper).attributes('href')).toBeUndefined();
      });
    });
  },
);

describe('Foundational flow — group inherited enablement integration', () => {
  it('cannot be enabled for all projects of a group', async () => {
    const { wrapper } = await createIntegrationWrapper(AiCatalogItemShow, {
      provide: {
        ...GROUP_PROVIDE,
        glFeatures: { aiCatalogGroupInheritedConsumers: true },
        glAbilities: { adminAiCatalogItemConsumer: true },
      },
      props: {
        aiCatalogItem: createFlowWithPermissions({
          adminAiCatalogItem: false,
          foundational: true,
          withProjectConfig: false,
          withGroupConfig: false,
        }),
        version: { ...mockVersionProp, setActiveVersionKey: jest.fn() },
      },
      route: ROUTE_PRESETS.flowShow,
    });
    await waitForPromises();

    expectActions(wrapper, { 'enable-button': ACTION_STATE.HIDDEN });
  });
});
