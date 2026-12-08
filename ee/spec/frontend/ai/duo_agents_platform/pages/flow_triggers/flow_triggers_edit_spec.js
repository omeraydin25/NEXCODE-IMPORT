import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlEmptyState, GlLoadingIcon } from '@gitlab/ui';
import { createAlert } from '~/alert';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import FlowTriggersEdit from 'ee/ai/duo_agents_platform/pages/flow_triggers/flow_triggers_edit.vue';
import updateAiFlowTriggerMutation from 'ee/ai/duo_agents_platform/graphql/mutations/update_ai_flow_trigger.mutation.graphql';
import getAiFlowTriggersQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_ai_flow_triggers.query.graphql';
import FlowTriggerForm from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_form.vue';
import { setPreviousRoute } from 'ee/ai/duo_agents_platform/router/utils';
import { FLOW_TRIGGERS_INDEX_ROUTE } from 'ee/ai/duo_agents_platform/router/constants';
import {
  mockAiFlowTriggersResponse,
  mockEmptyAiFlowTriggersResponse,
  mockUpdateFlowTriggerSuccessMutation,
  mockUpdateFlowTriggerErrorMutation,
  mockTrigger,
  mockFlowTriggerFactory,
} from './mocks';

Vue.use(VueApollo);

jest.mock('~/alert');

describe('FlowTriggersEdit', () => {
  let wrapper;
  let updateFlowTriggerMock;
  let getFlowTriggerMock;

  const projectId = 'graphqlid::Project//1';
  const projectPath = 'group/path';
  const agentId = 1;
  const routeParams = { id: agentId };
  const previousRoute = { name: 'flows-show', params: { id: '123' } };

  const mockToast = {
    show: jest.fn(),
  };
  const mockRouter = {
    go: jest.fn(),
    push: jest.fn(),
  };

  const createWrapper = ({
    queryHandler = mockAiFlowTriggersResponse,
    duoAutomations = false,
    isGroupNamespace = false,
    aiCatalogItem = null,
    params = routeParams,
  } = {}) => {
    getFlowTriggerMock = jest.fn().mockResolvedValue(queryHandler);
    updateFlowTriggerMock = jest.fn().mockResolvedValue(mockUpdateFlowTriggerSuccessMutation);
    const apolloProvider = createMockApollo([
      [getAiFlowTriggersQuery, getFlowTriggerMock],
      [updateAiFlowTriggerMutation, updateFlowTriggerMock],
    ]);

    wrapper = shallowMountExtended(FlowTriggersEdit, {
      apolloProvider,
      propsData: { aiCatalogItem },
      provide: {
        projectId,
        projectPath,
        isGroupNamespace,
        glFeatures: { duoAutomations },
      },
      mocks: {
        $route: {
          params,
        },
        $router: mockRouter,
        $toast: mockToast,
      },
    });
  };

  const findGlLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findGlEmptyState = () => wrapper.findComponent(GlEmptyState);
  const findForm = () => wrapper.findComponent(FlowTriggerForm);

  describe('Rendering', () => {
    it('renders loading icon while fetching data', async () => {
      createWrapper();

      expect(findGlLoadingIcon().exists()).toBe(true);

      await waitForPromises();

      expect(findGlLoadingIcon().exists()).toBe(false);
    });

    describe('when request succeeds but returns no triggers', () => {
      beforeEach(async () => {
        createWrapper({ queryHandler: mockEmptyAiFlowTriggersResponse });
        await waitForPromises();
      });

      it('renders empty state', () => {
        expect(findGlEmptyState().exists()).toBe(true);
        expect(findGlEmptyState().props('title')).toBe('Trigger not found.');
      });

      it('renders automation empty state title when duoAutomations is enabled', async () => {
        createWrapper({ queryHandler: mockEmptyAiFlowTriggersResponse, duoAutomations: true });
        await waitForPromises();

        expect(findGlEmptyState().props('title')).toBe('Automation not found.');
      });
    });

    describe('when request succeeds', () => {
      beforeEach(async () => {
        createWrapper();
        await waitForPromises();
      });

      it('does not render empty state', () => {
        expect(findGlEmptyState().exists()).toBe(false);
      });
    });

    describe('when request fails', () => {
      beforeEach(async () => {
        createWrapper({ queryHandler: jest.fn().mockRejectedValue(new Error()) });
        await waitForPromises();
      });

      it('renders empty state', () => {
        expect(findGlEmptyState().exists()).toBe(true);
      });

      it('creates an alert', () => {
        expect(createAlert).toHaveBeenCalled();
      });
    });
  });

  describe('Form Submit', () => {
    beforeEach(async () => {
      createWrapper();
      await waitForPromises();
    });
    const { description, configPath, eventTypes, user } = mockTrigger;
    const formValues = {
      description,
      configPath,
      eventTypes,
      user,
    };

    const submitForm = () => findForm().vm.$emit('submit', formValues);

    it('sends an update request', () => {
      submitForm();

      expect(updateFlowTriggerMock).toHaveBeenCalledTimes(1);
      expect(updateFlowTriggerMock).toHaveBeenCalledWith({
        input: { ...formValues, id: mockTrigger.id },
      });
    });

    it('sets a loading state on the form while submitting', async () => {
      expect(findForm().props('isLoading')).toBe(false);

      await submitForm();

      expect(findForm().props('isLoading')).toBe(true);
    });

    describe('when request fails', () => {
      beforeEach(async () => {
        updateFlowTriggerMock.mockRejectedValue(new Error());
        submitForm();
        await waitForPromises();
      });

      it('sets error messages', () => {
        expect(findForm().props('errorMessages')).toEqual([
          'The trigger could not be updated. Try again.',
        ]);
        expect(findForm().props('isLoading')).toBe(false);
      });

      it('allows user to dismiss errors', async () => {
        await findForm().vm.$emit('dismiss-errors');

        expect(findForm().props('errorMessages')).toEqual([]);
      });
    });

    describe('when request succeeds but returns error', () => {
      beforeEach(async () => {
        updateFlowTriggerMock.mockResolvedValue(mockUpdateFlowTriggerErrorMutation);
        submitForm();
        await waitForPromises();
      });

      it('shows an alert', () => {
        expect(findForm().props('errorMessages')).toEqual([
          mockUpdateFlowTriggerErrorMutation.data.aiFlowTriggerUpdate.errors[0],
        ]);
        expect(findForm().props('isLoading')).toBe(false);
      });
    });

    describe('when request succeeds', () => {
      beforeEach(async () => {
        setPreviousRoute(previousRoute);

        submitForm();
        await waitForPromises();
      });

      it('shows toast', () => {
        expect(mockToast.show).toHaveBeenCalledWith('Trigger updated successfully.');
      });

      it('navigates to previous route when previousRoute exists', () => {
        expect(mockRouter.push).toHaveBeenCalledWith(previousRoute);
      });
    });
  });

  describe('Form Cancel', () => {
    beforeEach(async () => {
      createWrapper();
      await waitForPromises();
    });

    it('navigates to previous route when previousRoute exists', async () => {
      setPreviousRoute(previousRoute);

      await findForm().vm.$emit('cancel');

      expect(mockRouter.push).toHaveBeenCalledWith(previousRoute);
    });

    it('navigates to flow triggers index when previousRoute does not exist', async () => {
      setPreviousRoute(null);

      await findForm().vm.$emit('cancel');

      expect(mockRouter.push).toHaveBeenCalledWith({ name: FLOW_TRIGGERS_INDEX_ROUTE });
    });
  });

  describe('in a group namespace', () => {
    beforeEach(async () => {
      createWrapper({
        isGroupNamespace: true,
        params: { id: '30', triggerId: '1' },
        aiCatalogItem: {
          id: 'gid://gitlab/Ai::Catalog::Item/30',
          name: 'Developer',
          itemType: 'FLOW',
          foundationalFlowReference: 'developer/v1',
          configurationForGroup: {
            id: 'gid://gitlab/Ai::Catalog::ItemConsumer/7',
            flowTriggers: [mockTrigger],
          },
        },
      });
      await waitForPromises();
    });

    it('passes the flow of the group consumer to the form', () => {
      expect(findForm().props('groupCatalogItem')).toMatchObject({
        id: 'gid://gitlab/Ai::Catalog::ItemConsumer/7',
        name: 'Developer',
        foundationalFlowReference: 'developer/v1',
      });
    });
  });

  describe('goals', () => {
    it('passes the stored goals to the form', async () => {
      createWrapper({
        queryHandler: {
          data: {
            project: {
              id: 'gid://gitlab/Project/1000000',
              aiFlowTriggers: {
                nodes: [mockFlowTriggerFactory({ goals: { mention: 'Summarize the thread.' } })],
                __typename: 'AiFlowTriggerConnection',
              },
              __typename: 'Project',
            },
          },
        },
      });
      await waitForPromises();

      expect(findForm().props('initialValues').goals).toEqual({
        mention: 'Summarize the thread.',
      });
    });

    it('defaults to no goals when the trigger has none', async () => {
      createWrapper();
      await waitForPromises();

      expect(findForm().props('initialValues').goals).toEqual({});
    });
  });

  describe('on-finish settings', () => {
    // Without them the form starts empty, and a save with no edits erases the stored settings.
    it('passes the stored settings to the form', async () => {
      createWrapper({
        queryHandler: {
          data: {
            project: {
              id: 'gid://gitlab/Project/1000000',
              aiFlowTriggers: {
                nodes: [
                  mockFlowTriggerFactory({
                    statusOnFinish: 'In review',
                    readyMergeRequestsOnFinish: true,
                  }),
                ],
                __typename: 'AiFlowTriggerConnection',
              },
              __typename: 'Project',
            },
          },
        },
      });
      await waitForPromises();

      expect(findForm().props('initialValues')).toMatchObject({
        statusOnFinish: 'In review',
        readyMergeRequestsOnFinish: true,
      });
    });

    it('defaults to no settings when the trigger has none', async () => {
      createWrapper();
      await waitForPromises();

      expect(findForm().props('initialValues')).toMatchObject({
        statusOnFinish: null,
        readyMergeRequestsOnFinish: false,
      });
    });
  });
});
