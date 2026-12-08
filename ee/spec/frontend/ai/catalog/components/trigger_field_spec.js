import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlDisclosureDropdown, GlToggle } from '@gitlab/ui';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createAlert } from '~/alert';
import ConfirmActionModal from '~/vue_shared/components/confirm_action_modal.vue';
import AiCatalogItemField from 'ee/ai/catalog/components/ai_catalog_item_field.vue';
import AutomationModal from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/automation_modal.vue';
import TriggerField from 'ee/ai/catalog/components/trigger_field.vue';
import FlowTriggerEventTokens from 'ee/ai/duo_agents_platform/components/common/flow_trigger_event_tokens.vue';
import aiCatalogFlowQuery from 'ee/ai/catalog/graphql/queries/ai_catalog_flow.query.graphql';
import updateAiFlowTrigger from 'ee/ai/duo_agents_platform/graphql/mutations/update_ai_flow_trigger.mutation.graphql';
import deleteAiFlowTrigger from 'ee/ai/duo_agents_platform/graphql/mutations/delete_ai_flow_trigger.mutation.graphql';
import {
  FLOW_TRIGGERS_EDIT_ROUTE,
  FLOW_TRIGGERS_NEW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import {
  mockAiCatalogFlowResponse,
  mockFlow,
  mockFlowConfigurationForProject,
  mockFlowTrigger,
  mockFlowTriggerSecond,
  mockItemConfigurationForGroup,
} from '../mock_data';

jest.mock('~/alert');

Vue.use(VueApollo);

const mockUpdateSuccess = {
  data: {
    aiFlowTriggerUpdate: {
      aiFlowTrigger: {
        id: mockFlowTrigger.id,
        active: false,
        eventTypes: [0],
        filter: {},
        goals: {},
        statusOnFinish: null,
        readyMergeRequestsOnFinish: false,
        __typename: 'AiFlowTrigger',
      },
      errors: [],
      errorReason: null,
    },
  },
};

const mockUpdateWithErrors = {
  data: {
    aiFlowTriggerUpdate: {
      aiFlowTrigger: null,
      errors: ['Trigger could not be updated'],
      errorReason: null,
    },
  },
};

const mockDeleteSuccess = {
  data: {
    aiFlowTriggerDelete: {
      errors: [],
    },
  },
};

const mockDeleteWithErrors = {
  data: {
    aiFlowTriggerDelete: {
      errors: ['Trigger could not be deleted'],
    },
  },
};

describe('TriggerFieldSpec', () => {
  let wrapper;
  let updateHandler;
  let deleteHandler;
  let flowQueryHandler;
  const toastShow = jest.fn();

  const createComponent = ({ props = {}, provide = {}, handlers = {} } = {}) => {
    updateHandler = handlers.update || jest.fn().mockResolvedValue(mockUpdateSuccess);
    deleteHandler = handlers.delete || jest.fn().mockResolvedValue(mockDeleteSuccess);
    flowQueryHandler = jest.fn().mockResolvedValue(mockAiCatalogFlowResponse);

    const mockApollo = createMockApollo([
      [updateAiFlowTrigger, updateHandler],
      [deleteAiFlowTrigger, deleteHandler],
      [aiCatalogFlowQuery, flowQueryHandler],
    ]);
    // The delete mutation awaits a refetch of the flow query. refetchQueries only
    // refetches active queries, so subscribe to make it observable (mirrors VueApollo).
    mockApollo.defaultClient
      .watchQuery({
        query: aiCatalogFlowQuery,
        variables: {
          id: mockFlow.id,
          projectId: 'gid://gitlab/Project/1',
          groupId: 'gid://gitlab/Group/1',
        },
      })
      .subscribe();

    wrapper = shallowMountExtended(TriggerField, {
      apolloProvider: mockApollo,
      propsData: {
        item: mockFlow,
        ...props,
      },
      provide,
      mocks: {
        $toast: { show: toastShow },
      },
    });
  };

  const withTriggers = () => ({
    props: {
      item: { ...mockFlow, configurationForProject: mockFlowConfigurationForProject },
    },
    provide: {
      glAbilities: {
        createAiFlowTrigger: true,
        updateAiFlowTrigger: true,
        deleteAiFlowTrigger: true,
      },
    },
  });

  afterEach(() => {
    jest.clearAllMocks();
  });

  const findEventTokens = () => wrapper.findComponent(FlowTriggerEventTokens);
  const findAllEventTokens = () => wrapper.findAllComponents(FlowTriggerEventTokens);
  const findAllToggles = () => wrapper.findAllComponents(GlToggle);
  const findAllDropdowns = () => wrapper.findAllComponents(GlDisclosureDropdown);
  const findModal = () => wrapper.findComponent(ConfirmActionModal);

  describe('field title', () => {
    it('renders the "Automations" title', () => {
      createComponent(withTriggers());

      expect(wrapper.findComponent(AiCatalogItemField).props('title')).toBe('Automations');
    });
  });

  describe('when flowTriggers is empty', () => {
    const manageAbilities = {
      createAiFlowTrigger: true,
      updateAiFlowTrigger: true,
      deleteAiFlowTrigger: true,
    };
    const projectItem = {
      ...mockFlow,
      configurationForProject: { ...mockFlowConfigurationForProject, flowTriggers: [] },
    };
    const groupItem = {
      ...mockFlow,
      configurationForProject: null,
      configurationForGroup: { ...mockItemConfigurationForGroup, flowTriggers: [] },
    };

    const findWarning = () => wrapper.findComponent(GlAlert);
    const findEmptyState = () => wrapper.findByTestId('no-automations-empty-state');
    const findAddButton = () => wrapper.findComponentByTestId('add-automation-button');

    describe.each`
      namespace    | item           | isGroupNamespace | warning
      ${'project'} | ${projectItem} | ${false}         | ${"This flow is enabled but has no automation, so it won't run in this project."}
      ${'group'}   | ${groupItem}   | ${true}          | ${"This flow is enabled but has no automation, so it won't run in any project in Group 1."}
    `('on a $namespace page', ({ item, isGroupNamespace, warning }) => {
      describe('when user can manage triggers', () => {
        beforeEach(() => {
          createComponent({
            props: { item },
            provide: { isGroupNamespace, glAbilities: manageAbilities },
          });
        });

        it('renders the warning alert', () => {
          expect(findWarning().props('variant')).toBe('warning');
          expect(findWarning().text()).toBe(warning);
        });

        it('renders the empty state with an "Add automation" button', () => {
          expect(findEmptyState().text()).toContain('No automations.');
          expect(findAddButton().text()).toBe('Add automation');
          expect(findAddButton().props('to')).toEqual({ name: FLOW_TRIGGERS_NEW_ROUTE });
        });

        it('does not render the trigger event tokens', () => {
          expect(findEventTokens().exists()).toBe(false);
        });
      });

      describe('when user cannot manage triggers', () => {
        beforeEach(() => {
          createComponent({
            props: { item },
            provide: {
              isGroupNamespace,
              glAbilities: {
                createAiFlowTrigger: false,
                updateAiFlowTrigger: false,
                deleteAiFlowTrigger: false,
              },
            },
          });
        });

        it('renders the warning and "No automations." without actions', () => {
          expect(findWarning().text()).toBe(warning);
          expect(findEmptyState().text()).toBe('No automations.');
          expect(findAddButton().exists()).toBe(false);
          expect(findAllDropdowns()).toHaveLength(0);
        });
      });
    });

    it('does not HTML-escape the group name in the warning', () => {
      createComponent({
        props: {
          item: {
            ...groupItem,
            configurationForGroup: {
              ...groupItem.configurationForGroup,
              group: { ...groupItem.configurationForGroup.group, fullName: 'Group & Co' },
            },
          },
        },
        provide: { isGroupNamespace: true, glAbilities: manageAbilities },
      });

      expect(findWarning().text()).toBe(
        "This flow is enabled but has no automation, so it won't run in any project in Group & Co.",
      );
    });

    it('does not render the warning when the item is not enabled', () => {
      createComponent({
        props: { item: { ...mockFlow, configurationForProject: null } },
        provide: { glAbilities: manageAbilities },
      });

      expect(findWarning().exists()).toBe(false);
      expect(findEmptyState().exists()).toBe(true);
    });
  });

  describe('when flowTriggers exist and user can manage triggers', () => {
    beforeEach(() => {
      createComponent(withTriggers());
    });

    it('renders a token group per stored trigger', () => {
      const eventTokens = findAllEventTokens();

      expect(eventTokens).toHaveLength(2);
      expect(eventTokens.at(0).props('flowTrigger')).toEqual(mockFlowTrigger);
      expect(eventTokens.at(1).props('flowTrigger')).toEqual(mockFlowTriggerSecond);
    });

    it('renders a toggle per trigger reflecting its active state', () => {
      const toggles = findAllToggles();

      expect(toggles).toHaveLength(2);
      expect(toggles.at(0).props('value')).toBe(true);
      expect(toggles.at(1).props('value')).toBe(false);
    });

    it('renders an actions dropdown per trigger with Edit and Delete items', () => {
      const dropdowns = findAllDropdowns();

      expect(dropdowns).toHaveLength(2);

      const firstItems = dropdowns.at(0).props('items');
      expect(firstItems).toHaveLength(2);
      expect(firstItems[0].text).toBe('Edit');
      expect(firstItems[0].to).toEqual({
        name: FLOW_TRIGGERS_EDIT_ROUTE,
        params: { id: 73 },
      });
      expect(firstItems[1].text).toBe('Delete');

      expect(dropdowns.at(1).props('items')[0].to).toEqual({
        name: FLOW_TRIGGERS_EDIT_ROUTE,
        params: { id: 74 },
      });
    });
  });

  describe('when user cannot manage triggers', () => {
    beforeEach(() => {
      createComponent({
        props: {
          item: { ...mockFlow, configurationForProject: mockFlowConfigurationForProject },
        },
        provide: {
          glAbilities: {
            createAiFlowTrigger: false,
            updateAiFlowTrigger: false,
            deleteAiFlowTrigger: false,
          },
        },
      });
    });

    it('renders the trigger event tokens', () => {
      expect(findEventTokens().exists()).toBe(true);
    });

    it('does not render toggles or actions dropdowns', () => {
      expect(findAllToggles()).toHaveLength(0);
      expect(findAllDropdowns()).toHaveLength(0);
    });
  });

  describe.each`
    ability                  | toggleDisabled | expectedItems
    ${'updateAiFlowTrigger'} | ${false}       | ${['Edit']}
    ${'deleteAiFlowTrigger'} | ${true}        | ${['Delete']}
  `('when user only has $ability', ({ ability, toggleDisabled, expectedItems }) => {
    beforeEach(() => {
      createComponent({
        props: {
          item: { ...mockFlow, configurationForProject: mockFlowConfigurationForProject },
        },
        provide: { glAbilities: { [ability]: true } },
      });
    });

    it(`sets the toggle disabled to ${toggleDisabled}`, () => {
      expect(findAllToggles().at(0).props('disabled')).toBe(toggleDisabled);
    });

    it(`shows only the ${expectedItems} action`, () => {
      expect(
        findAllDropdowns()
          .at(0)
          .props('items')
          .map(({ text }) => text),
      ).toEqual(expectedItems);
    });
  });

  describe('editing a trigger when duoAutomations is enabled', () => {
    const findAutomationModal = () => wrapper.findComponent(AutomationModal);
    const selectEdit = async () => {
      findAllDropdowns().at(0).props('items')[0].action();
      await nextTick();
    };

    beforeEach(() => {
      const options = withTriggers();
      createComponent({
        ...options,
        provide: { ...options.provide, glFeatures: { duoAutomations: true } },
      });
    });

    it('opens the automation modal instead of linking to the edit page', async () => {
      expect(findAllDropdowns().at(0).props('items')[0].to).toBeUndefined();
      expect(findAutomationModal().exists()).toBe(false);

      await selectEdit();

      expect(findAutomationModal().props('automation')).toEqual(mockFlowTrigger);
    });

    it('closes the modal when it is hidden', async () => {
      await selectEdit();
      await findAutomationModal().vm.$emit('hidden');

      expect(findAutomationModal().exists()).toBe(false);
    });

    it('refetches the flow when the automation is saved', async () => {
      await waitForPromises();
      flowQueryHandler.mockClear();
      await selectEdit();

      findAutomationModal().vm.$emit('saved');
      await waitForPromises();

      expect(flowQueryHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe('editing a trigger with different instructions per event', () => {
    const mixedTrigger = {
      ...mockFlowTrigger,
      eventTypes: [0, 1],
      goals: { mention: 'Answer the question.', assign: 'Fix the bug.' },
    };
    const abilities = {
      createAiFlowTrigger: true,
      updateAiFlowTrigger: true,
      deleteAiFlowTrigger: true,
    };

    it.each`
      namespace    | configuration                                                   | isGroupNamespace
      ${'project'} | ${{ configurationForProject: mockFlowConfigurationForProject }} | ${false}
      ${'group'}   | ${{ configurationForGroup: mockItemConfigurationForGroup }}     | ${true}
    `('opens the modal on a $namespace flow', async ({ configuration, isGroupNamespace }) => {
      const [key, value] = Object.entries(configuration)[0];
      createComponent({
        props: {
          item: { ...mockFlow, [key]: { ...value, flowTriggers: [mixedTrigger] } },
        },
        provide: {
          isGroupNamespace,
          glAbilities: abilities,
          glFeatures: { duoAutomations: true },
        },
      });

      findAllDropdowns().at(0).props('items')[0].action();
      await nextTick();

      expect(wrapper.findComponent(AutomationModal).props('automation')).toEqual(mixedTrigger);
    });
  });

  describe('trigger source by namespace', () => {
    const configurationForGroup = {
      ...mockItemConfigurationForGroup,
      flowTriggers: [mockFlowTriggerSecond],
    };

    it('does not list group triggers on a project page with only a group configuration', () => {
      createComponent({
        props: { item: { ...mockFlow, configurationForProject: null, configurationForGroup } },
        provide: {
          glAbilities: {
            createAiFlowTrigger: true,
            updateAiFlowTrigger: true,
            deleteAiFlowTrigger: true,
          },
        },
      });

      expect(findAllEventTokens()).toHaveLength(0);
      expect(findAllToggles()).toHaveLength(0);
      expect(findAllDropdowns()).toHaveLength(0);
    });

    it('lists only the group triggers on a group page', () => {
      createComponent({
        props: {
          item: {
            ...mockFlow,
            configurationForProject: mockFlowConfigurationForProject,
            configurationForGroup,
          },
        },
        provide: {
          isGroupNamespace: true,
          glAbilities: {
            createAiFlowTrigger: true,
            updateAiFlowTrigger: true,
            deleteAiFlowTrigger: true,
          },
        },
      });

      expect(findAllEventTokens()).toHaveLength(1);
      expect(findEventTokens().props('flowTrigger')).toEqual(mockFlowTriggerSecond);
    });
  });

  describe('editing a group trigger when duoAutomations is enabled', () => {
    const findAutomationModal = () => wrapper.findComponent(AutomationModal);
    const configurationForGroup = {
      ...mockItemConfigurationForGroup,
      flowTriggers: [mockFlowTrigger],
    };

    beforeEach(async () => {
      createComponent({
        props: { item: { ...mockFlow, configurationForGroup } },
        provide: {
          isGroupNamespace: true,
          glAbilities: {
            createAiFlowTrigger: true,
            updateAiFlowTrigger: true,
            deleteAiFlowTrigger: true,
          },
          glFeatures: { duoAutomations: true },
        },
      });
      findAllDropdowns().at(0).props('items')[0].action();
      await nextTick();
    });

    it('passes the group flow to the modal as its target', () => {
      expect(findAutomationModal().props()).toMatchObject({
        automation: mockFlowTrigger,
        catalogItem: {
          id: configurationForGroup.id,
          item: {
            id: mockFlow.id,
            name: mockFlow.name,
            itemType: mockFlow.itemType,
            acceptsTriggerGoal: mockFlow.acceptsTriggerGoal,
            foundationalFlowReference: mockFlow.foundationalFlowReference,
          },
          parentItemConsumer: null,
        },
      });
    });
  });

  describe('adding a trigger when duoAutomations is enabled', () => {
    const findAutomationModal = () => wrapper.findComponent(AutomationModal);
    const createEmptyComponent = ({ item, provide = {} }) =>
      createComponent({
        props: { item },
        provide: {
          glAbilities: {
            createAiFlowTrigger: true,
            updateAiFlowTrigger: true,
            deleteAiFlowTrigger: true,
          },
          glFeatures: { duoAutomations: true },
          ...provide,
        },
      });
    const addTrigger = async (options) => {
      createEmptyComponent(options);
      wrapper.findComponentByTestId('add-automation-button').vm.$emit('click');
      await nextTick();
    };

    it('opens the modal for the project flow', async () => {
      const configurationForProject = { ...mockFlowConfigurationForProject, flowTriggers: [] };
      await addTrigger({ item: { ...mockFlow, configurationForProject } });

      expect(findAutomationModal().props()).toMatchObject({
        automation: null,
        catalogItem: { id: configurationForProject.id },
      });
    });

    it('opens the modal for the group flow', async () => {
      const configurationForGroup = { ...mockItemConfigurationForGroup, flowTriggers: [] };
      await addTrigger({
        item: { ...mockFlow, configurationForProject: null, configurationForGroup },
        provide: { isGroupNamespace: true },
      });

      expect(findAutomationModal().props()).toMatchObject({
        automation: null,
        catalogItem: { id: configurationForGroup.id },
      });
    });

    it('closes the modal when it is hidden', async () => {
      const configurationForProject = { ...mockFlowConfigurationForProject, flowTriggers: [] };
      await addTrigger({ item: { ...mockFlow, configurationForProject } });
      findAutomationModal().vm.$emit('hidden');
      await nextTick();

      expect(findAutomationModal().exists()).toBe(false);
    });
  });

  describe('editing a project trigger when duoAutomations is enabled', () => {
    it('passes the project flow to the modal as its target', async () => {
      const options = withTriggers();
      createComponent({
        ...options,
        provide: { ...options.provide, glFeatures: { duoAutomations: true } },
      });
      findAllDropdowns().at(0).props('items')[0].action();
      await nextTick();

      expect(wrapper.findComponent(AutomationModal).props('catalogItem')).toMatchObject({
        id: mockFlowConfigurationForProject.id,
        item: { id: mockFlow.id },
      });
    });
  });

  describe('when item is foundational', () => {
    beforeEach(() => {
      createComponent({
        props: {
          item: {
            ...mockFlow,
            foundational: true,
            configurationForProject: mockFlowConfigurationForProject,
          },
        },
        provide: {
          glAbilities: {
            createAiFlowTrigger: true,
            updateAiFlowTrigger: true,
            deleteAiFlowTrigger: true,
          },
        },
      });
    });

    it('does not render toggles or actions dropdowns', () => {
      expect(findAllToggles()).toHaveLength(0);
      expect(findAllDropdowns()).toHaveLength(0);
    });
  });

  describe('toggling a trigger', () => {
    describe('when the mutation succeeds', () => {
      beforeEach(async () => {
        createComponent(withTriggers());
        findAllToggles().at(0).vm.$emit('change', false);
        await waitForPromises();
      });

      it('calls the update mutation with the trigger id and new state', () => {
        expect(updateHandler).toHaveBeenCalledWith({
          input: { id: mockFlowTrigger.id, active: false },
        });
      });

      it('shows the off confirmation toast', () => {
        expect(toastShow).toHaveBeenCalledWith('Automation turned off');
      });
    });

    describe('when turning a trigger on', () => {
      beforeEach(async () => {
        createComponent(withTriggers());
        findAllToggles().at(1).vm.$emit('change', true);
        await waitForPromises();
      });

      it('shows the on confirmation toast', () => {
        expect(toastShow).toHaveBeenCalledWith('Automation turned on');
      });
    });

    describe('when the mutation returns errors', () => {
      beforeEach(async () => {
        createComponent({
          ...withTriggers(),
          handlers: { update: jest.fn().mockResolvedValue(mockUpdateWithErrors) },
        });
        findAllToggles().at(0).vm.$emit('change', false);
        await waitForPromises();
      });

      it('surfaces the error and does not show a toast', () => {
        expect(createAlert).toHaveBeenCalledWith({ message: 'Trigger could not be updated' });
        expect(toastShow).not.toHaveBeenCalled();
      });
    });

    describe('when the mutation rejects', () => {
      beforeEach(async () => {
        createComponent({
          ...withTriggers(),
          handlers: { update: jest.fn().mockRejectedValue(new Error('boom')) },
        });
        findAllToggles().at(0).vm.$emit('change', false);
        await waitForPromises();
      });

      it('surfaces a generic error', () => {
        expect(createAlert).toHaveBeenCalledWith(expect.objectContaining({ captureError: true }));
      });
    });
  });

  describe('deleting a trigger', () => {
    const openDeleteModal = async () => {
      const items = findAllDropdowns().at(0).props('items');
      items[1].action();
      await nextTick();
    };

    it('does not render the confirm modal until Delete is selected', () => {
      createComponent(withTriggers());

      expect(findModal().exists()).toBe(false);
    });

    describe('when Delete is selected', () => {
      beforeEach(async () => {
        createComponent(withTriggers());
        await openDeleteModal();
      });

      it('opens the confirm modal', () => {
        expect(findModal().exists()).toBe(true);
      });

      describe('and confirmed', () => {
        beforeEach(async () => {
          await findModal().props('actionFn')();
          await waitForPromises();
        });

        it('calls the delete mutation with the trigger id', () => {
          expect(deleteHandler).toHaveBeenCalledWith({ id: mockFlowTrigger.id });
        });

        it('shows a confirmation toast', () => {
          expect(toastShow).toHaveBeenCalledWith('Automation deleted successfully.');
        });

        it('closes the confirm modal', () => {
          expect(findModal().exists()).toBe(false);
        });
      });
    });

    describe('when the delete mutation returns errors', () => {
      beforeEach(async () => {
        createComponent({
          ...withTriggers(),
          handlers: { delete: jest.fn().mockResolvedValue(mockDeleteWithErrors) },
        });
        await openDeleteModal();
        await findModal().props('actionFn')();
        await waitForPromises();
      });

      it('surfaces the error and does not show a toast', () => {
        expect(createAlert).toHaveBeenCalledWith({ message: 'Trigger could not be deleted' });
        expect(toastShow).not.toHaveBeenCalled();
      });
    });

    describe('when the delete mutation rejects', () => {
      beforeEach(async () => {
        createComponent({
          ...withTriggers(),
          handlers: { delete: jest.fn().mockRejectedValue(new Error('boom')) },
        });
        await openDeleteModal();

        try {
          await findModal().props('actionFn')();
        } catch {
          // ConfirmActionModal rethrows; swallow so the assertion can run.
        }
        await waitForPromises();
      });

      it('surfaces a generic error', () => {
        expect(createAlert).toHaveBeenCalledWith(expect.objectContaining({ captureError: true }));
      });
    });
  });
});
