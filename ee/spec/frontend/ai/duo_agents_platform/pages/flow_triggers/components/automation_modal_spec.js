import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlCollapsibleListbox, GlFormGroup, GlModal, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import AutomationModal from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/automation_modal.vue';
import FlowTriggerConditions from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_conditions.vue';
import FlowTriggerOnFinishSettings from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_on_finish_settings.vue';
import ScheduleAccessNote from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/event_configurations/schedule_access_note.vue';
import UserSelect from '~/vue_shared/components/user_select/user_select.vue';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';
import createAiFlowTriggerMutation from 'ee/ai/duo_agents_platform/graphql/mutations/create_ai_flow_trigger.mutation.graphql';
import updateAiFlowTriggerMutation from 'ee/ai/duo_agents_platform/graphql/mutations/update_ai_flow_trigger.mutation.graphql';
import getCatalogConsumerItemsQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_catalog_consumer_items.query.graphql';
import projectServiceAccountRolesQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_project_service_account_roles.query.graphql';
import {
  mockCatalogFlowsResponseFactory,
  mockCatalogItemConsumerFactory,
  mockCreateFlowTriggerAccessErrorMutation,
  mockCreateFlowTriggerErrorMutation,
  mockCreateFlowTriggerSuccessMutation,
  mockFlowTriggerFactory,
  mockServiceAccountRolesResponse,
  mockUpdateFlowTriggerSuccessMutation,
} from '../mocks';

Vue.use(VueApollo);

describe('AutomationModal', () => {
  let wrapper;
  let createMock;
  let updateMock;
  let catalogItemsHandler;
  let serviceAccountRolesHandler;

  const projectPath = 'group/project';
  const mockToast = { show: jest.fn() };
  const hideMock = jest.fn();
  const developer = mockCatalogItemConsumerFactory({
    id: 3,
    itemId: 30,
    name: 'Developer',
    foundationalFlowReference: 'developer/v1',
  });
  const otherFlow = mockCatalogItemConsumerFactory({ serviceAccountId: 502 });
  const externalAgent = mockCatalogItemConsumerFactory({
    id: 4,
    itemId: 40,
    name: 'External agent',
    itemType: 'THIRD_PARTY_FLOW',
  });
  const unschedulableFlow = mockCatalogItemConsumerFactory({
    id: 5,
    itemId: 50,
    name: 'Unschedulable flow',
    schedulable: false,
  });

  const createComponent = ({
    automation = null,
    createResponse = mockCreateFlowTriggerSuccessMutation,
    catalogItems = [developer, otherFlow, externalAgent, unschedulableFlow],
    catalogItem = null,
    startMode,
    provide = {},
  } = {}) => {
    createMock = jest.fn().mockResolvedValue(createResponse);
    updateMock = jest.fn().mockResolvedValue(mockUpdateFlowTriggerSuccessMutation);
    catalogItemsHandler = jest
      .fn()
      .mockResolvedValue(mockCatalogFlowsResponseFactory(catalogItems));
    serviceAccountRolesHandler = jest.fn().mockResolvedValue(mockServiceAccountRolesResponse);

    wrapper = shallowMountExtended(AutomationModal, {
      apolloProvider: createMockApollo([
        [getCatalogConsumerItemsQuery, catalogItemsHandler],
        [projectServiceAccountRolesQuery, serviceAccountRolesHandler],
        [createAiFlowTriggerMutation, createMock],
        [updateAiFlowTriggerMutation, updateMock],
      ]),
      propsData: { automation, catalogItem, startMode },
      provide: {
        projectPath,
        projectId: '1',
        glAbilities: { readAiCatalogFlow: true, createAiCatalogThirdPartyFlow: true },
        ...provide,
      },
      mocks: { $toast: mockToast },
      stubs: {
        GlModal: stubComponent(GlModal, { methods: { hide: hideMock } }),
        GlFormGroup,
        GlSprintf,
      },
    });

    return waitForPromises();
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findTargetListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findConditions = () => wrapper.findComponent(FlowTriggerConditions);
  const findInstructionsHelpLink = () =>
    wrapper
      .findAllComponents(HelpPageLink)
      .wrappers.find(
        (link) => link.props('href') === 'user/duo_agent_platform/flows/custom_flows_schema',
      );
  const findGoal = () => wrapper.findComponentByTestId('automation-goal');
  const findUseTriggerGoals = () => wrapper.findComponentByTestId('automation-use-trigger-goals');
  const useTriggerGoals = (value = true) => {
    findUseTriggerGoals().vm.$emit('input', value);
    return nextTick();
  };
  const findOnFinishSettings = () => wrapper.findComponent(FlowTriggerOnFinishSettings);

  const fillIn = async ({ eventTypes = ['mention'], goal = 'Fix it' } = {}) => {
    wrapper.findComponentByTestId('automation-name').vm.$emit('input', 'Weekly check');
    findConditions().vm.$emit('update:event-types', eventTypes);
    findConditions().vm.$emit('update:filter-valid', true);
    await nextTick();
    findGoal().vm.$emit('input', goal);
  };

  const submit = () => {
    findModal().vm.$emit('primary', { preventDefault: jest.fn() });
    return waitForPromises();
  };

  describe('when creating from a flow page', () => {
    beforeEach(() => createComponent({ catalogItem: otherFlow }));

    it('preselects and locks the flow', () => {
      expect(findTargetListbox().props()).toMatchObject({
        selected: otherFlow.id,
        disabled: true,
      });
    });

    it('creates the automation for that flow', async () => {
      await fillIn();
      await submit();

      expect(createMock).toHaveBeenCalledWith({
        input: expect.objectContaining({ aiCatalogItemConsumerId: otherFlow.id }),
      });
    });
  });

  describe('when creating from the Event view', () => {
    beforeEach(() => createComponent({ startMode: 'event' }));

    it('starts the conditions with an event draft', () => {
      expect(findConditions().props('startMode')).toBe('event');
    });
  });

  describe('when creating', () => {
    beforeEach(() => createComponent());

    it('defaults to Duo Developer and shows its service account role', () => {
      expect(findModal().props('title')).toBe('New automation');
      expect(findTargetListbox().props()).toMatchObject({
        selected: developer.id,
        toggleText: 'Developer',
      });
      expect(wrapper.findByTestId('automation-permissions').text()).toBe('Permissions: Developer');
    });

    it('starts the conditions with a schedule draft', () => {
      expect(findConditions().props('startMode')).toBe('scheduled');
    });

    it('creates an active automation with the instructions on every event type', async () => {
      await fillIn({ eventTypes: ['mention', 'assign'], goal: ' Fix it ' });
      await submit();

      expect(createMock).toHaveBeenCalledWith({
        input: {
          description: 'Weekly check',
          eventTypes: [0, 1],
          filter: {},
          goals: { mention: 'Fix it', assign: 'Fix it' },
          aiCatalogItemConsumerId: developer.id,
          configPath: null,
          userId: null,
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
          projectPath,
          active: true,
        },
      });
      expect(mockToast.show).toHaveBeenCalledWith('Automation created successfully.');
      expect(wrapper.emitted('saved')).toHaveLength(1);
      expect(hideMock).toHaveBeenCalled();
    });

    it('does not show the instructions help for Duo Developer', () => {
      expect(findGoal().exists()).toBe(true);
      expect(findInstructionsHelpLink()).toBeUndefined();
    });

    it('shows the instructions help for a custom flow', async () => {
      findTargetListbox().vm.$emit('select', otherFlow.id);
      await nextTick();

      expect(wrapper.text()).toContain('This flow might not use these instructions');
      expect(findInstructionsHelpLink().props('anchor')).toBe('goal-values');
    });

    it('requires instructions for Duo Developer only', async () => {
      await fillIn({ goal: '' });
      await submit();

      expect(createMock).not.toHaveBeenCalled();
      expect(wrapper.findByTestId('automation-goal-optional').exists()).toBe(false);

      findTargetListbox().vm.$emit('select', otherFlow.id);
      await submit();

      expect(wrapper.findByTestId('automation-goal-optional').exists()).toBe(true);
      expect(createMock).toHaveBeenCalledWith({
        input: expect.objectContaining({ aiCatalogItemConsumerId: otherFlow.id, goals: {} }),
      });
    });

    it.each`
      case                       | setUp
      ${'no name'}               | ${() => wrapper.findComponentByTestId('automation-name').vm.$emit('input', ' ')}
      ${'no configuration path'} | ${() => findTargetListbox().vm.$emit('select', 'config_path')}
      ${'unfinished conditions'} | ${() => findConditions().vm.$emit('update:filter-valid', false)}
    `('does not save with $case', async ({ setUp }) => {
      await fillIn();
      setUp();
      await submit();

      expect(createMock).not.toHaveBeenCalled();
    });

    it('sends the configuration path and service account for a configuration file', async () => {
      findTargetListbox().vm.$emit('select', 'config_path');
      await fillIn();
      wrapper
        .findComponentByTestId('automation-config-path')
        .vm.$emit('input', ' flows/check.yml ');
      wrapper.findComponent(UserSelect).vm.$emit('input', [{ id: 'gid://gitlab/User/5' }]);
      await submit();

      expect(createMock).toHaveBeenCalledWith({
        input: expect.objectContaining({
          aiCatalogItemConsumerId: null,
          configPath: 'flows/check.yml',
          userId: 'gid://gitlab/User/5',
          goals: { mention: 'Fix it' },
        }),
      });
    });

    it('lists service accounts without the Code Review account', async () => {
      findTargetListbox().vm.$emit('select', 'config_path');
      await nextTick();
      const account = { id: 'gid://gitlab/User/5', username: 'automations-bot' };
      const data = {
        project: {
          projectMembers: {
            nodes: [{ user: null }, { user: { username: 'duo-code-review-1' } }, { user: account }],
          },
        },
      };

      expect(wrapper.findComponent(UserSelect).props('customSearchUsersProcessor')(data)).toEqual([
        account,
      ]);
    });

    it('shows mutation errors and keeps the modal open', async () => {
      await createComponent({ createResponse: mockCreateFlowTriggerErrorMutation });
      await fillIn();
      await submit();

      expect(wrapper.findByTestId('automation-modal-errors').text()).toBe('No input was provided.');
      expect(hideMock).not.toHaveBeenCalled();
      expect(wrapper.emitted('saved')).toBeUndefined();
    });

    describe('when the access check refuses the instructions', () => {
      const accessError =
        'Instructions cannot be changed on a scheduled automation that runs with more permissions than your own';
      const findInstructionsGroup = () => wrapper.findComponentByTestId('automation-instructions');

      beforeEach(async () => {
        await createComponent({ createResponse: mockCreateFlowTriggerAccessErrorMutation });
        await fillIn({ eventTypes: ['scheduled'] });
        await submit();
      });

      it('shows the error on the instructions field instead of the alert', () => {
        expect(findInstructionsGroup().props()).toMatchObject({
          state: false,
          invalidFeedback: accessError,
        });
        expect(wrapper.findByTestId('automation-modal-errors').exists()).toBe(false);
        expect(hideMock).not.toHaveBeenCalled();
      });

      it('clears the error when the instructions change', async () => {
        findGoal().vm.$emit('input', 'Something else');
        await nextTick();

        expect(findInstructionsGroup().props('state')).toBe(null);
      });
    });

    it('shows the schedule notice only with a schedule', async () => {
      expect(wrapper.findByTestId('automation-schedule-notice').exists()).toBe(false);

      await fillIn({ eventTypes: ['scheduled'] });

      expect(wrapper.findByTestId('automation-schedule-notice').exists()).toBe(true);
    });

    it('discloses the dedicated service account in the schedule notice', async () => {
      await fillIn({ eventTypes: ['scheduled'] });

      expect(
        wrapper
          .findByTestId('automation-schedule-notice')
          .findComponent(ScheduleAccessNote)
          .exists(),
      ).toBe(true);
    });

    describe('flow of the conditions', () => {
      const selectTarget = async (value) => {
        findTargetListbox().vm.$emit('select', value);
        await nextTick();
      };

      describe.each`
        description               | target           | expected
        ${'Duo Developer'}        | ${developer.id}  | ${'developer/v1'}
        ${'another flow'}         | ${otherFlow.id}  | ${null}
        ${'a configuration file'} | ${'config_path'} | ${null}
      `('when the target is $description', ({ target, expected }) => {
        beforeEach(async () => {
          await selectTarget(target);
        });

        it('passes its flow to the conditions', () => {
          expect(findConditions().props('foundationalFlowReference')).toBe(expected);
        });
      });
    });

    describe('schedule support', () => {
      const selectTarget = async (value) => {
        findTargetListbox().vm.$emit('select', value);
        await nextTick();
      };

      it('is on for a catalog flow', async () => {
        await selectTarget(otherFlow.id);

        expect(findConditions().props('scheduleSupported')).toBe(true);
      });

      it('is off for a configuration file automation', async () => {
        await selectTarget('config_path');

        expect(findConditions().props('scheduleSupported')).toBe(false);
      });

      it('is off for an external agent', async () => {
        await selectTarget(externalAgent.id);

        expect(findConditions().props('scheduleSupported')).toBe(false);
      });

      it('is off for a flow that does not support schedules', async () => {
        await selectTarget(unschedulableFlow.id);

        expect(findConditions().props('scheduleSupported')).toBe(false);
      });

      it('drops a configured schedule when the target stops supporting it', async () => {
        await fillIn({ eventTypes: ['scheduled'] });
        expect(findConditions().props('eventTypes')).toEqual(['scheduled']);

        await selectTarget(externalAgent.id);

        expect(findConditions().props('eventTypes')).toEqual([]);
      });
    });
    it('shows one instructions field and no option for different instructions', async () => {
      await fillIn({ eventTypes: ['mention', 'assign'] });

      expect(findUseTriggerGoals().exists()).toBe(false);
      expect(findConditions().props('goalSupported')).toBe(false);
    });
  });

  describe('when editing', () => {
    const automation = mockFlowTriggerFactory({
      eventTypes: [0],
      goals: { mention: 'Old goal' },
      configPath: null,
    });

    const prepare = async (options) => {
      await createComponent({ automation, ...options });
      findConditions().vm.$emit('update:filter-valid', true);
    };

    it('ignores triggers without instructions when picking the default', async () => {
      await prepare({
        automation: { ...automation, eventTypes: [0, 1, 2], goals: { mention: 'Old goal' } },
      });

      expect(findGoal().props('value')).toBe('Old goal');
      expect(findConditions().props('goals')).toEqual({});
      expect(findUseTriggerGoals().exists()).toBe(false);
      expect(wrapper.text()).not.toContain('Default instructions');
    });

    it('calls the shared field the default once a trigger has its own instructions', async () => {
      await prepare({
        automation: {
          ...automation,
          eventTypes: [0, 1, 2],
          goals: { mention: 'A', assign: 'A', assign_reviewer: 'B' },
        },
      });

      expect(findGoal().props('value')).toBe('A');
      expect(findUseTriggerGoals().props('checked')).toBe(true);
      expect(findConditions().props()).toMatchObject({
        goals: { assign_reviewer: 'B' },
        goalSupported: true,
        usesDefaultGoal: true,
      });
      expect(wrapper.text()).toContain('Default instructions');
    });

    it("keeps each event's own instructions when saved without edits", async () => {
      const goals = { mention: 'A', assign: 'A', assign_reviewer: 'B' };
      await prepare({ automation: { ...automation, eventTypes: [0, 1, 2], goals } });
      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: expect.objectContaining({ goals }),
      });
    });

    describe('with different instructions for its events', () => {
      const prepareDiffering = (overrides = {}) =>
        prepare({
          automation: {
            ...automation,
            eventTypes: [0, 1, 2],
            goals: { mention: 'A', assign: 'A', assign_reviewer: 'B' },
            ...overrides,
          },
        });
      const setDeveloperGoals = async (goal, goals) => {
        findGoal().vm.$emit('input', goal);
        findConditions().vm.$emit('update:goals', goals);
        await nextTick();
      };

      it('applies the shared instructions to every event once the option is off', async () => {
        await prepareDiffering();
        await useTriggerGoals(false);
        await submit();

        expect(updateMock).toHaveBeenCalledWith({
          input: expect.objectContaining({
            goals: { mention: 'A', assign: 'A', assign_reviewer: 'A' },
          }),
        });
      });

      it('uses the default for an event whose own instructions are blank', async () => {
        await prepareDiffering();
        findConditions().vm.$emit('update:goals', { assign_reviewer: '  ' });
        await submit();

        expect(updateMock).toHaveBeenCalledWith({
          input: expect.objectContaining({
            goals: { mention: 'A', assign: 'A', assign_reviewer: 'A' },
          }),
        });
      });

      it('saves without default instructions when every event has its own', async () => {
        const goals = { mention: 'X', assign: 'Y', assign_reviewer: 'B' };
        await prepareDiffering({ aiCatalogItemConsumer: developer });
        await setDeveloperGoals('', goals);
        await submit();

        expect(updateMock).toHaveBeenCalledWith({ input: expect.objectContaining({ goals }) });
      });

      it('requires default instructions when an event has none', async () => {
        await prepareDiffering({ aiCatalogItemConsumer: developer });
        await setDeveloperGoals('', { assign_reviewer: 'B' });
        await submit();

        expect(updateMock).not.toHaveBeenCalled();
      });
    });

    it('prefills the automation and saves changes', async () => {
      await prepare();

      expect(findModal().props('title')).toBe('Edit automation');
      expect(findModal().props('actionPrimary').text).toBe('Save changes');
      expect(findConditions().props('startMode')).toBeNull();
      expect(findTargetListbox().props('selected')).toBe(automation.aiCatalogItemConsumer.id);
      expect(findGoal().props('value')).toBe('Old goal');

      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: {
          id: automation.id,
          description: 'Test trigger',
          eventTypes: [0],
          filter: {},
          goals: { mention: 'Old goal' },
          aiCatalogItemConsumerId: automation.aiCatalogItemConsumer.id,
          configPath: null,
          userId: null,
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        },
      });
    });

    it('saves the created_by_flow and draft rules under each merge request event type', async () => {
      const fieldRules = [
        { field: 'created_by_flow', operator: 'in', value: [true] },
        { field: 'draft', operator: 'in', value: [false] },
      ];
      const filter = {
        merge_request: {
          rules: [{ field: 'action', operator: 'in', value: ['approved'] }, ...fieldRules],
        },
        merge_request_code_conflict: { rules: fieldRules },
      };
      await prepare({
        automation: { ...automation, eventTypes: [6, 5], filter, goals: {} },
      });

      expect(findConditions().props('filter')).toEqual({
        merge_request: {
          rules: [
            { field: 'action', operator: 'in', value: ['approved', 'code_conflict'] },
            ...fieldRules,
          ],
        },
      });

      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: expect.objectContaining({ eventTypes: [6, 5], filter }),
      });
    });

    it('keeps the configuration file and service account', async () => {
      await createComponent({
        automation: { ...automation, aiCatalogItemConsumer: null, configPath: 'flows/a.yml' },
      });
      findConditions().vm.$emit('update:filter-valid', true);
      await submit();

      expect(findTargetListbox().props('selected')).toBe('config_path');
      expect(updateMock).toHaveBeenCalledWith({
        input: expect.objectContaining({
          aiCatalogItemConsumerId: null,
          configPath: 'flows/a.yml',
          userId: automation.user.id,
        }),
      });
    });

    it('drops stored goals for a flow that does not accept them', async () => {
      const noGoalFlow = mockCatalogItemConsumerFactory({
        id: 4,
        itemId: 40,
        acceptsTriggerGoal: false,
      });
      await prepare({ catalogItems: [developer, otherFlow, noGoalFlow] });
      findTargetListbox().vm.$emit('select', noGoalFlow.id);
      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: expect.objectContaining({ aiCatalogItemConsumerId: noGoalFlow.id, goals: {} }),
      });
    });

    it('keeps a flow that is not in the catalog list', async () => {
      await prepare({ catalogItems: [developer] });

      expect(findTargetListbox().props('toggleText')).toBe('Test Flow');

      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: expect.objectContaining({
          aiCatalogItemConsumerId: automation.aiCatalogItemConsumer.id,
          goals: { mention: 'Old goal' },
        }),
      });
    });
  });

  describe('on-finish settings', () => {
    const statusChangedFilter = (actions, statusNames) => ({
      work_item: {
        rules: [
          { field: 'action', operator: 'in', value: actions },
          ...(statusNames ? [{ field: 'status.name', operator: 'in', value: statusNames }] : []),
        ],
      },
    });
    const ruleMetFilter = statusChangedFilter(['status_changed'], ['Ready for development']);
    const bothFlagsOn = { dapSoftwareFactory: true, aiFlowTriggerChaining: true };
    const automation = mockFlowTriggerFactory({
      eventTypes: [7],
      filter: ruleMetFilter,
      goals: {},
      configPath: null,
      statusOnFinish: 'In review',
      readyMergeRequestsOnFinish: true,
    });

    const prepare = async ({ glFeatures = bothFlagsOn, ...options } = {}) => {
      await createComponent({ automation, provide: { glFeatures }, ...options });
      findConditions().vm.$emit('update:filter-valid', true);
    };

    describe.each`
      name                       | glFeatures
      ${'Software Factory'}      | ${{ aiFlowTriggerChaining: true }}
      ${'flow trigger chaining'} | ${{ dapSoftwareFactory: true }}
    `('without $name', ({ glFeatures }) => {
      beforeEach(() => prepare({ glFeatures }));

      it('does not render the section', () => {
        expect(findOnFinishSettings().exists()).toBe(false);
      });
    });

    describe('without a work item event type', () => {
      beforeEach(() => prepare({ automation: { ...automation, eventTypes: [0], filter: {} } }));

      it('does not render the section', () => {
        expect(findOnFinishSettings().exists()).toBe(false);
      });
    });

    describe('with stored settings', () => {
      beforeEach(() => prepare());

      it('renders the section enabled with the stored settings', () => {
        expect(findOnFinishSettings().props()).toMatchObject({
          statusOnFinish: 'In review',
          readyMergeRequestsOnFinish: true,
          disabled: false,
          triggerStatusNames: ['Ready for development'],
        });
      });

      it('keeps the stored settings when the section is not touched', async () => {
        await submit();

        expect(updateMock).toHaveBeenCalledWith({
          input: expect.objectContaining({
            statusOnFinish: 'In review',
            readyMergeRequestsOnFinish: true,
          }),
        });
      });

      it('saves changed settings', async () => {
        findOnFinishSettings().vm.$emit('update:status-on-finish', 'Done');
        findOnFinishSettings().vm.$emit('update:ready-merge-requests-on-finish', false);
        await submit();

        expect(updateMock).toHaveBeenCalledWith({
          input: expect.objectContaining({
            statusOnFinish: 'Done',
            readyMergeRequestsOnFinish: false,
          }),
        });
      });

      it('saves cleared settings', async () => {
        findOnFinishSettings().vm.$emit('update:status-on-finish', null);
        await submit();

        expect(updateMock).toHaveBeenCalledWith({
          input: expect.objectContaining({ statusOnFinish: null }),
        });
      });

      // The model refuses the settings without the rule.
      describe('when the rule breaks', () => {
        beforeEach(async () => {
          findConditions().vm.$emit('update:filter', statusChangedFilter(['created']));
          await nextTick();
        });

        it('disables the section', () => {
          expect(findOnFinishSettings().props('disabled')).toBe(true);
        });

        it('clears the settings on save', async () => {
          await submit();

          expect(updateMock).toHaveBeenCalledWith({
            input: expect.objectContaining({
              statusOnFinish: null,
              readyMergeRequestsOnFinish: false,
            }),
          });
        });
      });

      describe('with a work item type rule', () => {
        beforeEach(async () => {
          findConditions().vm.$emit('update:filter', {
            work_item: {
              rules: [
                ...ruleMetFilter.work_item.rules,
                { field: 'work_item_type_id', operator: 'in', value: [5] },
              ],
            },
          });
          await nextTick();
        });

        it('passes the type IDs of the work item condition', () => {
          expect(findOnFinishSettings().props()).toMatchObject({
            disabled: false,
            triggerWorkItemTypeIds: [5],
          });
        });
      });
    });

    describe('when creating', () => {
      beforeEach(async () => {
        await createComponent({ provide: { glFeatures: bothFlagsOn } });
        await fillIn({ eventTypes: ['work_item'] });
        findConditions().vm.$emit('update:filter', ruleMetFilter);
        await nextTick();
      });

      it('saves the settings', async () => {
        findOnFinishSettings().vm.$emit('update:status-on-finish', 'In review');
        findOnFinishSettings().vm.$emit('update:ready-merge-requests-on-finish', true);
        await submit();

        expect(createMock).toHaveBeenCalledWith({
          input: expect.objectContaining({
            statusOnFinish: 'In review',
            readyMergeRequestsOnFinish: true,
          }),
        });
      });
    });
  });

  describe('when editing in a group namespace', () => {
    const groupConsumer = mockCatalogItemConsumerFactory({
      id: 50,
      itemId: 500,
      name: 'Group flow',
    });
    // Group triggers come from the flow's group configuration, which has no consumer field.
    const automation = {
      ...mockFlowTriggerFactory({ eventTypes: [0], goals: { mention: 'Old goal' } }),
      aiCatalogItemConsumer: undefined,
      configPath: null,
    };

    const prepare = async (options = {}) => {
      await createComponent({
        automation,
        catalogItem: groupConsumer,
        provide: { isGroupNamespace: true, projectPath: undefined, projectId: undefined },
        ...options,
      });
      findConditions().vm.$emit('update:filter-valid', true);
    };

    it('does not query project catalog items or service account roles', async () => {
      await prepare();

      expect(catalogItemsHandler).not.toHaveBeenCalled();
      expect(serviceAccountRolesHandler).not.toHaveBeenCalled();
    });

    it('locks the target to the group flow, without a configuration file option', async () => {
      await prepare();

      expect(findTargetListbox().props()).toMatchObject({
        selected: groupConsumer.id,
        toggleText: 'Group flow',
        disabled: true,
        items: [
          {
            text: 'Flows and external agents',
            options: [{ value: groupConsumer.id, text: 'Group flow' }],
          },
        ],
      });
    });

    it('shows the instructions when the group flow accepts a goal', async () => {
      await prepare();

      expect(findGoal().props('value')).toBe('Old goal');
    });

    it('hides the instructions when the group flow refuses a goal', async () => {
      await prepare({
        catalogItem: mockCatalogItemConsumerFactory({ id: 50, acceptsTriggerGoal: false }),
      });

      expect(findGoal().exists()).toBe(false);
    });

    it('marks schedules unsupported, even for a catalog flow', async () => {
      await prepare();

      expect(findConditions().props('scheduleSupported')).toBe(false);
    });

    describe('when the group flow is Duo Developer', () => {
      beforeEach(async () => {
        await prepare({
          catalogItem: mockCatalogItemConsumerFactory({
            id: 50,
            foundationalFlowReference: 'developer/v1',
          }),
        });
      });

      it('passes its flow to the conditions', () => {
        expect(findConditions().props('foundationalFlowReference')).toBe('developer/v1');
      });
    });

    it('saves against the group consumer', async () => {
      await prepare();
      await submit();

      expect(updateMock).toHaveBeenCalledWith({
        input: {
          id: automation.id,
          description: automation.description,
          eventTypes: [0],
          filter: {},
          goals: { mention: 'Old goal' },
          aiCatalogItemConsumerId: groupConsumer.id,
          configPath: null,
          userId: null,
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        },
      });
    });
  });

  describe('when creating in a group namespace', () => {
    const groupPath = 'my-group';
    const groupConsumer = mockCatalogItemConsumerFactory({ id: 50, itemId: 500 });

    beforeEach(async () => {
      await createComponent({
        catalogItem: groupConsumer,
        provide: {
          isGroupNamespace: true,
          groupPath,
          projectPath: undefined,
          projectId: undefined,
        },
      });
      await fillIn();
      await submit();
    });

    it('creates the automation against the group path', () => {
      const { input } = createMock.mock.calls[0][0];

      expect(input).toMatchObject({
        aiCatalogItemConsumerId: groupConsumer.id,
        groupPath,
        active: true,
      });
      expect(input).not.toHaveProperty('projectPath');
    });
  });
});
