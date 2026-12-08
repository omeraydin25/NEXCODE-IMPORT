import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlForm, GlFormTextarea, GlFormRadioGroup, GlFormInput, GlSprintf } from '@gitlab/ui';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import UserSelect from '~/vue_shared/components/user_select/user_select.vue';
import ErrorsAlert from '~/vue_shared/components/errors_alert.vue';
import FormGroup from 'ee/ai/catalog/components/form_group.vue';
import { FOUNDATIONAL_FLOW_REFERENCE_CODE_REVIEW } from 'ee/ai/catalog/constants';
import FlowTriggerForm from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_form.vue';
import getCatalogConsumerItemsQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_catalog_consumer_items.query.graphql';
import projectServiceAccountRolesQuery from 'ee/ai/duo_agents_platform/graphql/queries/get_project_service_account_roles.query.graphql';
import AiLegalDisclaimer from 'ee/ai/duo_agents_platform/components/common/ai_legal_disclaimer.vue';
import {
  FLOW_TRIGGER_TYPES,
  FLOW_TRIGGER_TYPE_PIPELINE_HOOKS,
  FLOW_TRIGGER_TYPE_MERGE_REQUEST,
  FLOW_TRIGGER_TYPE_WORK_ITEM,
} from 'ee/ai/duo_agents_platform/constants';
import FlowTriggerConditions from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_conditions.vue';
import FlowTriggerOnFinishSettings from 'ee/ai/duo_agents_platform/pages/flow_triggers/components/flow_trigger_on_finish_settings.vue';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';
import {
  mockCatalogFlowsResponse,
  mockCatalogFlowsResponseFactory,
  mockCatalogItemConsumerFactory,
  mockServiceAccountRolesResponse,
} from '../mocks';

Vue.use(VueApollo);

describe('FlowTriggerForm', () => {
  let wrapper;

  const catalogFlowsHandler = jest.fn();
  const serviceAccountRolesHandler = jest.fn();

  const findErrorsAlert = () => wrapper.findComponent(ErrorsAlert);
  const findForm = () => wrapper.findComponent(GlForm);
  const findDescription = () => wrapper.findComponent(GlFormTextarea);
  const findConditions = () => wrapper.findComponent(FlowTriggerConditions);
  const findOnFinishSettings = () => wrapper.findComponent(FlowTriggerOnFinishSettings);
  const findFlowGroup = () => wrapper.find('[data-testid="trigger-agent-group"]');
  const findFlowSelect = () => wrapper.findComponent('[data-testid="trigger-agent-listbox"]');
  const findUserSelect = () => wrapper.findComponent(UserSelect);
  const findServiceAccountRole = () => wrapper.findByTestId('service-account-role');
  const findServiceAccountRoleLink = () => findServiceAccountRole().findComponent(HelpPageLink);
  const findConfigModeRadio = () => wrapper.findComponent(GlFormRadioGroup);
  const findConfigPathInput = () => wrapper.findComponent(GlFormInput);
  const findSubmitButton = () => wrapper.findByTestId('trigger-submit-button');
  const findCancelButton = () => wrapper.findComponentByTestId('trigger-cancel-button');
  const findAiLegalDisclaimer = () => wrapper.findComponent(AiLegalDisclaimer);

  const toStringValues = (valueInts) =>
    valueInts.map((vi) => FLOW_TRIGGER_TYPES.find((t) => t.valueInt === vi)?.value);

  const defaultProps = {
    mode: 'create',
    isLoading: false,
    errorMessages: [],
    projectPath: 'myProject',
    projectId: '123',
  };

  const buildInitialValues = (overrides = {}) => ({
    description: '',
    eventTypes: [],
    configPath: '',
    user: null,
    aiCatalogItemConsumer: {},
    filter: {},
    goals: {},
    statusOnFinish: null,
    readyMergeRequestsOnFinish: false,
    ...overrides,
  });

  const createWrapper = async (props = {}, provide = {}) => {
    const handlers = [
      [getCatalogConsumerItemsQuery, catalogFlowsHandler],
      [projectServiceAccountRolesQuery, serviceAccountRolesHandler],
    ];

    wrapper = shallowMountExtended(FlowTriggerForm, {
      apolloProvider: createMockApollo(handlers),
      propsData: { ...defaultProps, ...props },
      provide: {
        glAbilities: {
          readAiCatalogFlow: true,
          readAiCatalogThirdPartyFlow: true,
          createAiCatalogThirdPartyFlow: true,
        },
        ...provide,
      },
      stubs: {
        FormGroup,
        GlSprintf,
        HelpPageLink,
      },
    });

    await waitForPromises();
    return wrapper;
  };

  beforeEach(() => {
    catalogFlowsHandler.mockResolvedValue(mockCatalogFlowsResponse);
    serviceAccountRolesHandler.mockResolvedValue(mockServiceAccountRolesResponse);
  });

  describe('Default rendering', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    it('renders errors alert component with no errors', () => {
      expect(findErrorsAlert().exists()).toBe(true);
      expect(findErrorsAlert().props('errors')).toEqual([]);
    });

    it('renders form components', () => {
      expect(findForm().exists()).toBe(true);
      expect(findDescription().exists()).toBe(true);
      expect(findConditions().exists()).toBe(true);
      expect(findConfigModeRadio().exists()).toBe(true);
      expect(findSubmitButton().exists()).toBe(true);
      expect(findCancelButton().exists()).toBe(true);
      expect(findAiLegalDisclaimer().exists()).toBe(true);
    });

    it('does not show the service account field in catalog mode', () => {
      expect(findUserSelect().exists()).toBe(false);
    });
  });

  describe('Configuration Mode', () => {
    beforeEach(async () => {
      await createWrapper();
    });

    it('defaults to catalog mode', () => {
      expect(findFlowSelect().exists()).toBe(true);
      expect(findConfigPathInput().exists()).toBe(false);
      expect(findFlowGroup().attributes('label')).toBe('Flow or external agent');
      expect(findFlowSelect().props('headerText')).toBe('Select flow or external agent');
    });

    describe('when switching to manual mode', () => {
      it('shows config path input and hides flow select', async () => {
        await findConfigModeRadio().vm.$emit('input', 'manual');

        expect(findConfigPathInput().exists()).toBe(true);
        expect(findFlowSelect().exists()).toBe(false);
      });
    });

    describe('configMode initialization', () => {
      describe('when aiCatalogItemConsumer has an id', () => {
        beforeEach(async () => {
          await createWrapper({
            initialValues: buildInitialValues({
              configPath: 'some/path',
              aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
            }),
          });
        });

        it('defaults to catalog mode', () => {
          expect(findConfigModeRadio().attributes('checked')).toBe('catalog');
          expect(findFlowSelect().exists()).toBe(true);
          expect(findConfigPathInput().exists()).toBe(false);
        });
      });

      describe('when aiCatalogItemConsumer has no id', () => {
        describe('and configPath is empty', () => {
          beforeEach(async () => {
            await createWrapper({
              initialValues: buildInitialValues(),
            });
          });

          it('defaults to catalog mode', () => {
            expect(findConfigModeRadio().attributes('checked')).toBe('catalog');
            expect(findFlowSelect().exists()).toBe(true);
            expect(findConfigPathInput().exists()).toBe(false);
          });
        });

        describe('and configPath exists', () => {
          beforeEach(async () => {
            await createWrapper({
              initialValues: buildInitialValues({ configPath: 'existing/config/path.yml' }),
            });
          });

          it('defaults to manual mode', () => {
            expect(findConfigModeRadio().exists()).toBe(true);
            expect(findConfigModeRadio().attributes('checked')).toBe('manual');
            expect(findConfigPathInput().exists()).toBe(true);
            expect(findFlowSelect().exists()).toBe(false);
          });
        });
      });

      describe('when both readAiCatalogFlow and readAiCatalogThirdPartyFlow are false', () => {
        beforeEach(async () => {
          await createWrapper(
            {},
            {
              glAbilities: { readAiCatalogFlow: false, readAiCatalogThirdPartyFlow: false },
            },
          );
        });

        it('defaults to manual mode', () => {
          expect(findConfigModeRadio().exists()).toBe(false);
          expect(findFlowSelect().exists()).toBe(false);
          expect(findConfigPathInput().exists()).toBe(true);
        });
      });
    });
  });

  describe('Configuration source toggle', () => {
    describe('when readAiCatalogFlow, readAiCatalogThirdPartyFlow and createAiCatalogThirdPartyFlow are false', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: false,
              readAiCatalogThirdPartyFlow: false,
              createAiCatalogThirdPartyFlow: false,
            },
          },
        );
      });

      it('does not show the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(false);
      });
    });

    describe('when only readAiCatalogFlow is true', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: true,
              readAiCatalogThirdPartyFlow: false,
              createAiCatalogThirdPartyFlow: false,
            },
          },
        );
      });

      it('does not show the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(false);
      });
    });

    describe('when only readAiCatalogFlow and createAiCatalogThirdPartyFlow are true', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: true,
              readAiCatalogThirdPartyFlow: false,
              createAiCatalogThirdPartyFlow: true,
            },
          },
        );
      });

      it('shows the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(true);
      });
    });

    describe('when only readAiCatalogThirdPartyFlow is true', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: false,
              readAiCatalogThirdPartyFlow: true,
              createAiCatalogThirdPartyFlow: false,
            },
          },
        );
      });

      it('does not show the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(false);
      });
    });

    describe('when only readAiCatalogThirdPartyFlow and createAiCatalogThirdPartyFlow are true', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: false,
              readAiCatalogThirdPartyFlow: true,
              createAiCatalogThirdPartyFlow: true,
            },
          },
        );
      });

      it('shows the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(true);
      });
    });

    describe('when only createAiCatalogThirdPartyFlow is true', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: {
              readAiCatalogFlow: false,
              readAiCatalogThirdPartyFlow: false,
              createAiCatalogThirdPartyFlow: true,
            },
          },
        );
      });

      it('does not show the configuration source controls', () => {
        expect(findConfigModeRadio().exists()).toBe(false);
      });
    });
  });

  describe('Flow Selection', () => {
    describe('when there is a default value selected', () => {
      beforeEach(async () => {
        await createWrapper({
          initialValues: buildInitialValues({
            description: 'Initial description',
            eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt],
            configPath: 'initial/path',
            user: { id: 'gid://gitlab/User/1', name: 'Initial User' },
            aiCatalogItemConsumer: {
              id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1',
              name: 'Test Flow',
            },
          }),
        });
      });

      it('shows this value as selected', () => {
        expect(findFlowSelect().props().items).toHaveLength(2);
        expect(findFlowSelect().props().selected).toBe('gid://gitlab/Ai::Catalog::ItemConsumer/1');
      });
    });

    describe('when there are no default value selected', () => {
      beforeEach(async () => {
        await createWrapper();
      });

      it('shows default text', () => {
        expect(findFlowSelect().props('toggleText')).toBe('Select flow or external agent');

        expect(findFlowSelect().props().items).toHaveLength(2);
        expect(findFlowSelect().props().selected).toEqual([]);
      });

      describe('and user selects a flow', () => {
        const selectedValue = 'gid://gitlab/Ai::Catalog::ItemConsumer/1';

        beforeEach(async () => {
          await findFlowSelect().vm.$emit('select', selectedValue);
        });

        it('updates selected flow', () => {
          expect(findFlowSelect().props().items).toHaveLength(2);
          expect(findFlowSelect().props().selected).toBe(selectedValue);
        });

        it('shows correct toggle', async () => {
          expect(findFlowSelect().props('items')).toHaveLength(2);

          await findFlowSelect().vm.$emit('select', 'gid://gitlab/Ai::Catalog::ItemConsumer/1');

          expect(findFlowSelect().props('toggleText')).toBe('Test Flow');
        });
      });
    });

    describe('when the user searches', () => {
      beforeEach(async () => {
        await createWrapper();
      });

      it('fuzzy matches the search term against the flow names', async () => {
        await findFlowSelect().vm.$emit('search', 'anfl');

        expect(findFlowSelect().props('items')).toEqual([
          { value: 'gid://gitlab/Ai::Catalog::ItemConsumer/2', text: 'Another Flow' },
        ]);
      });
    });
  });

  describe('Event Type Selection', () => {
    it('forwards initial event types to the field as string values', async () => {
      await createWrapper({
        initialValues: buildInitialValues({
          eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt, FLOW_TRIGGER_TYPES[1].valueInt],
        }),
      });

      expect(findConditions().props('eventTypes')).toEqual([
        FLOW_TRIGGER_TYPES[0].value,
        FLOW_TRIGGER_TYPES[1].value,
      ]);
    });

    it('converts field string values back to valueInt on submit', async () => {
      await createWrapper();
      await findDescription().vm.$emit('input', 'desc');
      await findConditions().vm.$emit('update:event-types', [FLOW_TRIGGER_TYPES[0].value]);
      await findFlowSelect().vm.$emit('select', 'gid://gitlab/Ai::Catalog::ItemConsumer/1');
      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0].eventTypes).toEqual([FLOW_TRIGGER_TYPES[0].valueInt]);
    });
  });

  describe('User Selection', () => {
    beforeEach(async () => {
      await createWrapper();
      // Service account only applies in manual/config-path mode.
      await findConfigModeRadio().vm.$emit('input', 'manual');
    });

    it('shows correct user name when user is selected', async () => {
      const mockUser = { id: 1, name: 'Test User' };
      await findUserSelect().vm.$emit('input', [mockUser]);

      expect(findUserSelect().props('text')).toBe('Test User');
    });

    it('shows default text when no user is selected', () => {
      expect(findUserSelect().props('text')).toBe('Select a service account');
    });

    it('handles user select error', async () => {
      await findUserSelect().vm.$emit('error');

      expect(findErrorsAlert().props('errors')).toEqual([
        'An error occurred while fetching users.',
      ]);
    });

    it('processes users data and carries the project access level onto each user', () => {
      const user1 = { id: 1, name: 'User 1' };
      const user2 = { id: 2, name: 'User 2' };
      const data = {
        project: {
          projectMembers: {
            nodes: [
              { user: user1, accessLevel: { humanAccess: 'Developer' } },
              { user: user2, accessLevel: { humanAccess: 'Maintainer' } },
            ],
          },
        },
      };

      const processor = findUserSelect().props('customSearchUsersProcessor');
      const result = processor(data);

      expect(result).toEqual([
        { ...user1, humanAccess: 'Developer' },
        { ...user2, humanAccess: 'Maintainer' },
      ]);
    });

    it('handles empty users data', () => {
      const data = { project: { projectMembers: { nodes: [] } } };
      const processor = findUserSelect().props('customSearchUsersProcessor');
      const result = processor(data);

      expect(result).toEqual([]);
    });

    it('filters out the duo-code-review foundational flow service account', () => {
      const regularServiceAccount = { id: 1, name: 'Regular SA', username: 'ai-my-flow-acme' };
      const duoCodeReview = {
        id: 2,
        name: 'Duo Code Review',
        username: 'duo-code-review-acme',
      };
      const data = {
        project: {
          projectMembers: {
            nodes: [
              { user: regularServiceAccount, accessLevel: { humanAccess: 'Developer' } },
              { user: duoCodeReview, accessLevel: { humanAccess: 'Developer' } },
            ],
          },
        },
      };

      const processor = findUserSelect().props('customSearchUsersProcessor');
      const result = processor(data);

      expect(result).toEqual([{ ...regularServiceAccount, humanAccess: 'Developer' }]);
    });

    describe('service account role', () => {
      it('is hidden when no service account is selected', () => {
        expect(findServiceAccountRole().exists()).toBe(false);
      });

      it('relays the selected service account project role', async () => {
        await findUserSelect().vm.$emit('input', [
          { id: 1, name: 'Test SA', humanAccess: 'Developer' },
        ]);

        expect(findServiceAccountRole().text()).toBe(
          'The service account has the Developer role on this project.',
        );
      });

      it('links the role to the roles docs', async () => {
        await findUserSelect().vm.$emit('input', [
          { id: 1, name: 'Test SA', humanAccess: 'Developer' },
        ]);

        expect(findServiceAccountRoleLink().props('href')).toBe('user/permissions');
        expect(findServiceAccountRoleLink().props('anchor')).toBe('roles');
        expect(findServiceAccountRoleLink().text()).toBe('Developer role');
      });

      it('is hidden when the selected account has no known access level', async () => {
        await findUserSelect().vm.$emit('input', [{ id: 1, name: 'Test SA' }]);

        expect(findServiceAccountRole().exists()).toBe(false);
      });

      it('forwards the resolved role to the conditions for the schedule warning', async () => {
        await findUserSelect().vm.$emit('input', [
          { id: 1, name: 'Test SA', humanAccess: 'Developer' },
        ]);

        expect(findConditions().props('serviceAccountRole')).toBe('Developer');
      });
    });
  });

  describe('Form Submit', () => {
    describe('when in catalog mode', () => {
      const description = 'My description';
      const eventTypes = [FLOW_TRIGGER_TYPES[0].valueInt];
      const selectedFlow = 'gid://gitlab/Ai::Catalog::ItemConsumer/1';

      beforeEach(async () => {
        await createWrapper();
      });

      it('submits the form with selected flow and no service account', async () => {
        expect(findFlowSelect().props('items')).toHaveLength(2);
        expect(findUserSelect().exists()).toBe(false);

        await findDescription().vm.$emit('input', description);
        await findConditions().vm.$emit('update:event-types', toStringValues(eventTypes));
        await findFlowSelect().vm.$emit('select', selectedFlow);

        await findForm().vm.$emit('submit', { preventDefault: () => {} });

        expect(wrapper.emitted('submit')).toEqual([
          [
            {
              configPath: null,
              description,
              eventTypes,
              userId: null,
              aiCatalogItemConsumerId: selectedFlow,
              filter: {},
              goals: {},
              statusOnFinish: null,
              readyMergeRequestsOnFinish: false,
            },
          ],
        ]);
      });
    });

    describe('when editing a trigger that has a service account but is in catalog mode', () => {
      const description = 'My description';
      const eventTypes = [FLOW_TRIGGER_TYPES[0].valueInt];
      const consumerId = 'gid://gitlab/Ai::Catalog::ItemConsumer/1';

      beforeEach(async () => {
        await createWrapper({
          mode: 'edit',
          initialValues: buildInitialValues({
            user: { id: 'gid://gitlab/User/1', name: 'Test User' },
            aiCatalogItemConsumer: { id: consumerId },
          }),
        });
      });

      it('does not submit the service account user', async () => {
        expect(findUserSelect().exists()).toBe(false);

        await findDescription().vm.$emit('input', description);
        await findConditions().vm.$emit('update:event-types', toStringValues(eventTypes));

        await findForm().vm.$emit('submit', { preventDefault: () => {} });

        expect(wrapper.emitted('submit')).toEqual([
          [
            {
              configPath: null,
              description,
              eventTypes,
              userId: null,
              aiCatalogItemConsumerId: consumerId,
              filter: {},
              goals: {},
              statusOnFinish: null,
              readyMergeRequestsOnFinish: false,
            },
          ],
        ]);
      });
    });

    describe('when in manual mode', () => {
      const description = 'My description';
      const eventTypes = [FLOW_TRIGGER_TYPES[0].valueInt];
      const configPath = 'path/to/config.yml';
      const mockUser = { id: 'gid://gitlab/User/1', name: 'Test User' };

      beforeEach(async () => {
        await createWrapper();
      });

      it('submits the form with config path', async () => {
        await findConfigModeRadio().vm.$emit('input', 'manual');

        await findDescription().vm.$emit('input', description);
        await findConditions().vm.$emit('update:event-types', toStringValues(eventTypes));
        await findUserSelect().vm.$emit('input', [mockUser]);
        await findConfigPathInput().vm.$emit('input', configPath);

        await findForm().vm.$emit('submit', { preventDefault: () => {} });

        expect(wrapper.emitted('submit')).toEqual([
          [
            {
              configPath,
              description,
              eventTypes,
              userId: 'gid://gitlab/User/1',
              aiCatalogItemConsumerId: null,
              filter: {},
              goals: {},
              statusOnFinish: null,
              readyMergeRequestsOnFinish: false,
            },
          ],
        ]);
      });
    });

    describe('when no user is selected', () => {
      beforeEach(async () => {
        await createWrapper();
      });
      it('does not submit as userId is required', async () => {
        await findDescription().vm.$emit('input', 'Test description');
        await findConditions().vm.$emit('update:event-types', [FLOW_TRIGGER_TYPES[0].value]);
        // Don't select any user

        await findForm().vm.$emit('submit', { preventDefault: () => {} });

        expect(wrapper.emitted('submit')).toBeUndefined();
      });
    });
  });

  describe('Form Cancel', () => {
    it('emits cancel event when clicked', async () => {
      await createWrapper();
      await findCancelButton().vm.$emit('click');

      expect(wrapper.emitted('cancel')).toHaveLength(1);
    });
  });

  describe('Initial Values', () => {
    beforeEach(async () => {
      await createWrapper({
        initialValues: buildInitialValues({
          description: 'Initial description',
          eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt],
          configPath: 'initial/path',
          user: { id: 'gid://gitlab/User/1', name: 'Initial User' },
        }),
      });
    });

    it('sets initial values correctly', () => {
      expect(findDescription().props('value')).toBe('Initial description');
      expect(findConditions().props('eventTypes')).toEqual([FLOW_TRIGGER_TYPES[0].value]);

      expect(findUserSelect().props('value')).toEqual([
        { id: 'gid://gitlab/User/1', name: 'Initial User' },
      ]);
    });
  });

  describe('when the trigger has an unknown event type', () => {
    const submitForm = () => findForm().vm.$emit('submit', { preventDefault: () => {} });

    describe('next to a known event type', () => {
      beforeEach(async () => {
        await createWrapper({
          mode: 'edit',
          initialValues: buildInitialValues({
            description: 'My trigger',
            eventTypes: [0, 11],
            filter: { note_hooks: { rules: [] } },
            goals: { note_hooks: 'Reply to the note.' },
            aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
          }),
        });
      });

      it('passes it to the conditions as read-only', () => {
        expect(findConditions().props('eventTypes')).toEqual(['mention']);
        expect(findConditions().props('unknownEventTypes')).toEqual([11]);
      });

      it('submits it', async () => {
        await submitForm();

        expect(wrapper.emitted('submit')[0][0]).toMatchObject({
          eventTypes: [0, 11],
          filter: { note_hooks: { rules: [] } },
          goals: { note_hooks: 'Reply to the note.' },
        });
      });

      it('keeps it when a known event type is added', async () => {
        await findConditions().vm.$emit('update:event-types', ['mention', 'assign']);
        await submitForm();

        expect(wrapper.emitted('submit')[0][0].eventTypes).toEqual([0, 1, 11]);
      });

      it('keeps it when the known event type is removed', async () => {
        await findConditions().vm.$emit('update:event-types', []);

        expect(findConditions().props('unknownEventTypes')).toEqual([11]);

        await submitForm();

        expect(wrapper.emitted('submit')[0][0]).toMatchObject({
          eventTypes: [11],
          filter: { note_hooks: { rules: [] } },
          goals: { note_hooks: 'Reply to the note.' },
        });
      });
    });

    describe('as the only event type', () => {
      beforeEach(async () => {
        await createWrapper({
          mode: 'edit',
          initialValues: buildInitialValues({
            description: 'My trigger',
            eventTypes: [11],
            aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
          }),
        });
      });

      // The conditions spec covers that an unknown type alone counts as valid.
      it('can be saved', async () => {
        await findConditions().vm.$emit('update:filter-valid', true);
        await submitForm();

        expect(wrapper.emitted('submit')[0][0].eventTypes).toEqual([11]);
      });
    });
  });

  describe('merge_request initial value handling', () => {
    it('presents a stored merge_request_ready trigger as merge_request with Ready selected', async () => {
      await createWrapper({
        initialValues: buildInitialValues({ eventTypes: [4] }),
      });

      expect(findConditions().props('eventTypes')).toEqual(['merge_request']);
      expect(findConditions().props('filter')).toEqual({
        merge_request: { rules: [{ field: 'action', operator: 'in', value: ['ready'] }] },
      });
    });

    it('combines a merge_request_ready trigger with an existing approved merge_request trigger', async () => {
      await createWrapper({
        initialValues: buildInitialValues({
          eventTypes: [4, 6],
          filter: {
            merge_request: { rules: [{ field: 'action', operator: 'in', value: ['approved'] }] },
          },
        }),
      });

      expect(findConditions().props('eventTypes')).toEqual(['merge_request']);
      expect(findConditions().props('filter')).toEqual({
        merge_request: {
          rules: [{ field: 'action', operator: 'in', value: ['approved', 'ready'] }],
        },
      });
    });

    it('leaves non-merge_request event types untouched', async () => {
      await createWrapper({
        initialValues: buildInitialValues({ eventTypes: [0] }),
      });

      expect(findConditions().props('eventTypes')).toEqual([FLOW_TRIGGER_TYPES[0].value]);
      expect(findConditions().props('filter')).toEqual({});
    });

    it('preserves a stored merge_request_ready trigger on submit when the field is not touched', async () => {
      const mockUser = { id: 'gid://gitlab/User/1', name: 'Test User' };
      await createWrapper({
        initialValues: buildInitialValues({
          description: 'Existing',
          eventTypes: [4],
          user: mockUser,
          aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
        }),
      });

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0]).toMatchObject({
        eventTypes: [4],
        filter: {},
      });
    });

    describe('with created_by_flow and draft rules', () => {
      const fieldRules = [
        { field: 'created_by_flow', operator: 'in', value: [true] },
        { field: 'draft', operator: 'in', value: [false] },
      ];
      const storedFilter = {
        merge_request: {
          rules: [{ field: 'action', operator: 'in', value: ['approved'] }, ...fieldRules],
        },
        merge_request_code_conflict: { rules: fieldRules },
      };

      beforeEach(async () => {
        await createWrapper({
          initialValues: buildInitialValues({
            description: 'Existing',
            eventTypes: [6, 5],
            filter: storedFilter,
            user: { id: 'gid://gitlab/User/1', name: 'Test User' },
            aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
          }),
        });
      });

      // A merge_request_code_conflict key left in the form would be submitted after the
      // merge request event is removed, and the model rejects a key without its event type.
      it('presents the rules on the merge_request card only', () => {
        expect(findConditions().props('filter')).toEqual({
          merge_request: {
            rules: [
              { field: 'action', operator: 'in', value: ['approved', 'code_conflict'] },
              ...fieldRules,
            ],
          },
        });
      });

      it('submits the rules under each event type when the field is not touched', async () => {
        await findForm().vm.$emit('submit', { preventDefault: () => {} });

        const { eventTypes, filter } = wrapper.emitted('submit')[0][0];
        expect(eventTypes).toEqual([6, 5]);
        expect(filter).toEqual(storedFilter);
      });
    });
  });

  describe('FlowTriggerConditions integration', () => {
    const description = 'My description';
    const mockUser = { id: 'gid://gitlab/User/1', name: 'Test User' };
    const filter = {
      pipeline_hooks: {
        rules: [{ field: 'object_attributes.status', operator: 'in', value: ['failed'] }],
      },
    };

    beforeEach(async () => {
      await createWrapper();
      await findConfigModeRadio().vm.$emit('input', 'manual');
      await findDescription().vm.$emit('input', description);
      await findUserSelect().vm.$emit('input', [mockUser]);
      await findConfigPathInput().vm.$emit('input', 'path/to.yml');
    });

    it('forwards the filter as a prop to the builder', async () => {
      await findConditions().vm.$emit('update:filter', filter);

      expect(findConditions().props('filter')).toEqual(filter);
    });

    it('passes "agent or flow" as the item type label', () => {
      expect(findConditions().props('itemTypeLabel')).toBe('agent or flow');
    });

    it('includes the filter in the submit payload when the builder reports valid', async () => {
      await findConditions().vm.$emit('update:event-types', [
        FLOW_TRIGGER_TYPE_PIPELINE_HOOKS.value,
      ]);
      await findConditions().vm.$emit('update:filter', filter);
      await findConditions().vm.$emit('update:filter-valid', true);

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0].filter).toEqual(filter);
    });

    it('submits a new code_conflict selection as event_type 5 rather than merge_request (6)', async () => {
      await findConditions().vm.$emit('update:event-types', ['merge_request']);
      await findConditions().vm.$emit('update:filter', {
        merge_request: { rules: [{ field: 'action', operator: 'in', value: ['code_conflict'] }] },
      });
      await findConditions().vm.$emit('update:filter-valid', true);

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0]).toMatchObject({ eventTypes: [5], filter: {} });
    });

    // The backend enum has no `schedule` member, so it has no id to submit under. It must
    // not borrow one, which would store the schedule as a different event type entirely.
    it('omits a schedule from the payload rather than sending a placeholder id', async () => {
      await findConditions().vm.$emit('update:event-types', ['mention', 'schedule']);
      await findConditions().vm.$emit('update:filter-valid', true);

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0].eventTypes).toEqual([0]);
    });

    it('blocks submit and flips show-errors when the builder reports invalid', async () => {
      await findConditions().vm.$emit('update:event-types', [
        FLOW_TRIGGER_TYPE_PIPELINE_HOOKS.value,
      ]);
      await findConditions().vm.$emit('update:filter-valid', false);

      expect(findConditions().props('showErrors')).toBe(false);

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')).toBeUndefined();
      expect(findConditions().props('showErrors')).toBe(true);
    });
  });

  describe('Error handling', () => {
    beforeEach(async () => {
      await createWrapper();
      // Service account only applies in manual/config-path mode.
      await findConfigModeRadio().vm.$emit('input', 'manual');
    });

    describe('when errors are present', () => {
      beforeEach(async () => {
        await findUserSelect().vm.$emit('error');
      });

      it('shows errors in ErrorsAlert component', () => {
        expect(findErrorsAlert().props('errors')).toEqual([
          'An error occurred while fetching users.',
        ]);
      });

      describe('and errors are dismissed', () => {
        beforeEach(async () => {
          await findErrorsAlert().vm.$emit('dismiss');
        });

        it('clears the errors', () => {
          expect(findErrorsAlert().props('errors')).toEqual([]);
        });
      });
    });
  });

  describe('Apollo queries', () => {
    describe('catalog flows query', () => {
      beforeEach(async () => {
        await createWrapper();
      });

      it('fetches catalog flows on mount', () => {
        expect(catalogFlowsHandler).toHaveBeenCalledWith({
          projectId: 'gid://gitlab/Project/123',
          itemTypes: ['FLOW', 'THIRD_PARTY_FLOW'],
        });
      });

      it('handles catalog flows query error', async () => {
        catalogFlowsHandler.mockRejectedValue(new Error('Network error'));
        await createWrapper();

        expect(findErrorsAlert().props('errors')).toEqual([
          'An error occurred while fetching flows configured for this project.',
        ]);
      });

      it('filters out the Code Review foundational flow from the dropdown', async () => {
        catalogFlowsHandler.mockResolvedValue(
          mockCatalogFlowsResponseFactory([
            mockCatalogItemConsumerFactory(),
            mockCatalogItemConsumerFactory({
              id: 2,
              itemId: 20,
              name: 'Code Review',
              foundationalFlowReference: FOUNDATIONAL_FLOW_REFERENCE_CODE_REVIEW,
            }),
          ]),
        );
        await createWrapper();

        const items = findFlowSelect().props('items');
        expect(items.map((i) => i.text)).toEqual(['Test Flow']);
      });
    });
  });

  describe('catalogConfigModeTexts', () => {
    describe('when only readAiCatalogFlow is enabled', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: { readAiCatalogFlow: true, readAiCatalogThirdPartyFlow: false },
          },
        );
      });

      it('renders the form group label with only "flow"', () => {
        expect(findFlowGroup().attributes('label')).toBe('Flow');
      });

      it('shows default text with only "flow"', () => {
        expect(findFlowSelect().props('toggleText')).toBe('Select flow');
      });

      it('shows header text with only "flow"', () => {
        expect(findFlowSelect().props('headerText')).toBe('Select flow');
      });
    });

    describe('when only readAiCatalogThirdPartyFlow is enabled', () => {
      beforeEach(async () => {
        await createWrapper(
          {},
          {
            glAbilities: { readAiCatalogFlow: false, readAiCatalogThirdPartyFlow: true },
          },
        );
      });

      it('renders the form group label with only "external agent"', () => {
        expect(findFlowGroup().attributes('label')).toBe('External agent');
      });

      it('renders the placeholder text with only "agent"', () => {
        expect(findFlowSelect().props('toggleText')).toBe('Select external agent');
      });

      it('renders the header text with only "agent"', () => {
        expect(findFlowSelect().props('headerText')).toBe('Select external agent');
      });
    });
  });

  describe('flow of the conditions', () => {
    const selectFlow = async (id) => {
      await findFlowSelect().vm.$emit('select', `gid://gitlab/Ai::Catalog::ItemConsumer/${id}`);
      await waitForPromises();
    };

    beforeEach(() => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ foundationalFlowReference: 'developer/v1' }),
          mockCatalogItemConsumerFactory({ id: 2, itemId: 20, name: 'Other Flow' }),
        ]),
      );
    });

    describe('when no flow is chosen', () => {
      beforeEach(async () => {
        await createWrapper();
      });

      it('passes no flow', () => {
        expect(findConditions().props('foundationalFlowReference')).toBeNull();
      });
    });

    describe('when Duo Developer is chosen', () => {
      beforeEach(async () => {
        await createWrapper();
        await selectFlow(1);
      });

      it('passes the reference of Duo Developer', () => {
        expect(findConditions().props('foundationalFlowReference')).toBe('developer/v1');
      });
    });

    describe('when another flow is chosen', () => {
      beforeEach(async () => {
        await createWrapper();
        await selectFlow(2);
      });

      it('passes no flow', () => {
        expect(findConditions().props('foundationalFlowReference')).toBeNull();
      });
    });

    describe('when Duo Developer is chosen and the mode switches to a configuration file', () => {
      beforeEach(async () => {
        await createWrapper();
        await selectFlow(1);
        await findConfigModeRadio().vm.$emit('input', 'manual');
      });

      it('passes no flow', () => {
        expect(findConditions().props('foundationalFlowReference')).toBeNull();
      });
    });
  });

  describe('schedule support', () => {
    const selectFlow = async (id) => {
      await findFlowSelect().vm.$emit('select', `gid://gitlab/Ai::Catalog::ItemConsumer/${id}`);
      await waitForPromises();
    };

    it('is on for a catalog flow', async () => {
      await createWrapper();
      await selectFlow(1);

      expect(findConditions().props('scheduleSupported')).toBe(true);
    });

    it('is on before a flow is chosen', async () => {
      await createWrapper();

      expect(findConditions().props('scheduleSupported')).toBe(true);
    });

    it('is off for an external agent', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ itemType: 'THIRD_PARTY_FLOW' }),
        ]),
      );
      await createWrapper();
      await selectFlow(1);

      expect(findConditions().props('scheduleSupported')).toBe(false);
    });

    it('is off for a flow that does not support schedules', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([mockCatalogItemConsumerFactory({ schedulable: false })]),
      );
      await createWrapper();
      await selectFlow(1);

      expect(findConditions().props('scheduleSupported')).toBe(false);
    });

    it('is off in file path mode', async () => {
      await createWrapper({
        initialValues: buildInitialValues({ configPath: '/config/test.yml' }),
      });

      expect(findConditions().props('scheduleSupported')).toBe(false);
    });

    it('drops a configured schedule when the chosen flow stops supporting it', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ id: 1 }),
          mockCatalogItemConsumerFactory({ id: 2, itemId: 100, itemType: 'THIRD_PARTY_FLOW' }),
        ]),
      );
      await createWrapper();

      await selectFlow(1);
      await findConditions().vm.$emit('update:event-types', ['scheduled']);
      await findConditions().vm.$emit('update:filter', { scheduled: { cron: '0 2 * * *' } });
      expect(findConditions().props('eventTypes')).toEqual(['scheduled']);

      await selectFlow(2);

      expect(findConditions().props('scheduleSupported')).toBe(false);
      expect(findConditions().props('eventTypes')).toEqual([]);
      expect(findConditions().props('filter')).toEqual({});
    });
  });

  describe('goal support', () => {
    const selectedFlow = 'gid://gitlab/Ai::Catalog::ItemConsumer/1';

    const selectFlow = async () => {
      await findFlowSelect().vm.$emit('select', selectedFlow);
      await waitForPromises();
    };

    it('is on for a flow that accepts a trigger goal', async () => {
      await createWrapper();
      await selectFlow();

      expect(findConditions().props('goalSupported')).toBe(true);
      expect(findConditions().props('goalHelpVisible')).toBe(true);
    });

    it('hides the help text for a foundational flow', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ foundationalFlowReference: 'developer/v1' }),
        ]),
      );
      await createWrapper();
      await selectFlow();

      expect(findConditions().props('goalHelpVisible')).toBe(false);
    });

    it('is off for a flow that refuses a trigger goal', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ acceptsTriggerGoal: false }),
        ]),
      );
      await createWrapper();
      await selectFlow();

      expect(findConditions().props('goalSupported')).toBe(false);
    });

    // A config_path trigger has no catalog item, and the model allows a goal for it.
    it('is on in file path mode', async () => {
      await createWrapper({
        initialValues: buildInitialValues({ configPath: '/config/test.yml' }),
      });

      expect(findConditions().props('goalSupported')).toBe(true);
      expect(findConditions().props('goalHelpVisible')).toBe(true);
    });

    // Must keep one component instance: a fresh wrapper starts with empty goals and
    // would pass whether or not the watcher exists.
    it('clears the goals when the chosen flow stops supporting them', async () => {
      catalogFlowsHandler.mockResolvedValue(
        mockCatalogFlowsResponseFactory([
          mockCatalogItemConsumerFactory({ id: 1, acceptsTriggerGoal: true }),
          mockCatalogItemConsumerFactory({ id: 2, itemId: 100, acceptsTriggerGoal: false }),
        ]),
      );
      await createWrapper();

      await findFlowSelect().vm.$emit('select', 'gid://gitlab/Ai::Catalog::ItemConsumer/1');
      await findConditions().vm.$emit('update:goals', { mention: 'Summarize the thread.' });
      expect(findConditions().props('goals')).toEqual({ mention: 'Summarize the thread.' });

      await findFlowSelect().vm.$emit('select', 'gid://gitlab/Ai::Catalog::ItemConsumer/2');

      expect(findConditions().props('goalSupported')).toBe(false);
      expect(findConditions().props('goals')).toEqual({});
    });

    describe('when goals are stored but the flow refuses them', () => {
      const storedGoals = { merge_request: 'Summarise the change.' };
      const approvedFilter = {
        merge_request: { rules: [{ field: 'action', operator: 'in', value: ['approved'] }] },
      };

      const submitWithActions = async (actions) => {
        catalogFlowsHandler.mockResolvedValue(
          mockCatalogFlowsResponseFactory([
            mockCatalogItemConsumerFactory({ acceptsTriggerGoal: false }),
          ]),
        );
        await createWrapper({
          initialValues: buildInitialValues({
            eventTypes: [FLOW_TRIGGER_TYPE_MERGE_REQUEST.valueInt],
            filter: approvedFilter,
            goals: storedGoals,
          }),
        });
        await selectFlow();
        await findDescription().vm.$emit('input', 'My description');
        await findConditions().vm.$emit('update:filter', {
          merge_request: { rules: [{ field: 'action', operator: 'in', value: actions }] },
        });

        await findForm().vm.$emit('submit', { preventDefault: () => {} });
      };

      it('keeps a stored goal that no edit touched', async () => {
        await submitWithActions(['approved']);

        expect(wrapper.emitted('submit')[0][0].goals).toEqual(storedGoals);
      });

      // Adding a foldable action splits the card, and the fan-out would add a goal key.
      it('adds no goal for an event type the card splits into', async () => {
        await submitWithActions(['approved', 'code_conflict']);

        expect(wrapper.emitted('submit')[0][0].goals).toEqual(storedGoals);
      });
    });

    it('submits the goals the conditions panel reports', async () => {
      await createWrapper();
      await selectFlow();
      await findDescription().vm.$emit('input', 'My description');
      await findConditions().vm.$emit(
        'update:event-types',
        toStringValues([FLOW_TRIGGER_TYPES[0].valueInt]),
      );
      await findConditions().vm.$emit('update:goals', { mention: 'Summarise the thread.' });

      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')[0][0].goals).toEqual({ mention: 'Summarise the thread.' });
    });
  });

  describe('on-finish settings', () => {
    const workItemEventTypes = [FLOW_TRIGGER_TYPE_WORK_ITEM.valueInt];
    const statusChangedFilter = (actions, statusNames) => ({
      work_item: {
        rules: [
          { field: 'action', operator: 'in', value: actions },
          ...(statusNames ? [{ field: 'status.name', operator: 'in', value: statusNames }] : []),
        ],
      },
    });
    const ruleMetFilter = statusChangedFilter(['status_changed'], ['Ready for development']);
    const storedSettings = { statusOnFinish: 'In review', readyMergeRequestsOnFinish: true };
    const bothFlagsOn = { dapSoftwareFactory: true, aiFlowTriggerChaining: true };

    const createEditWrapper = ({
      eventTypes = workItemEventTypes,
      filter = ruleMetFilter,
      settings = storedSettings,
      glFeatures = bothFlagsOn,
    } = {}) =>
      createWrapper(
        {
          mode: 'edit',
          initialValues: buildInitialValues({
            description: 'My description',
            aiCatalogItemConsumer: { id: 'gid://gitlab/Ai::Catalog::ItemConsumer/1' },
            eventTypes,
            filter,
            ...settings,
          }),
        },
        { glFeatures },
      );

    const submit = async () => {
      await findForm().vm.$emit('submit', { preventDefault: () => {} });
      return wrapper.emitted('submit')[0][0];
    };

    describe.each`
      flag
      ${'dapSoftwareFactory'}
      ${'aiFlowTriggerChaining'}
    `('when the $flag flag is off', ({ flag }) => {
      beforeEach(async () => {
        await createEditWrapper({ glFeatures: { ...bothFlagsOn, [flag]: false } });
      });

      it('does not render the section', () => {
        expect(findOnFinishSettings().exists()).toBe(false);
      });

      it('keeps the stored settings', async () => {
        expect(await submit()).toMatchObject(storedSettings);
      });

      // The model refuses the settings without the rule, and the hidden fields cannot fix that.
      it('clears the stored settings when the rule breaks', async () => {
        await findConditions().vm.$emit(
          'update:filter',
          statusChangedFilter(['created', 'status_changed']),
        );

        expect(await submit()).toMatchObject({
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        });
      });
    });

    describe('when there is no work item event type', () => {
      beforeEach(async () => {
        await createEditWrapper({
          eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt],
          filter: {},
          settings: {},
        });
      });

      it('does not render the section', () => {
        expect(findOnFinishSettings().exists()).toBe(false);
      });

      it('submits no settings', async () => {
        expect(await submit()).toMatchObject({
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        });
      });
    });

    describe.each`
      name                                  | filter
      ${'Created only'}                     | ${statusChangedFilter(['created'])}
      ${'Created and Status changed'}       | ${statusChangedFilter(['created', 'status_changed'])}
      ${'Status changed without a status'}  | ${statusChangedFilter(['status_changed'])}
      ${'a scope that matches any rule'}    | ${{ work_item: { ...ruleMetFilter.work_item, match: 'any' } }}
      ${'an action the form does not know'} | ${statusChangedFilter(['status_changed', 'closed'], ['Ready for development'])}
    `('when the work item condition has $name', ({ filter }) => {
      beforeEach(async () => {
        await createEditWrapper({ filter, settings: {} });
      });

      it('renders the section disabled', () => {
        expect(findOnFinishSettings().props('disabled')).toBe(true);
      });
    });

    describe('when the work item condition has Status changed with a status', () => {
      beforeEach(async () => {
        await createEditWrapper();
      });

      it('renders the section enabled with the stored settings', () => {
        expect(findOnFinishSettings().props()).toEqual({
          statusOnFinish: 'In review',
          readyMergeRequestsOnFinish: true,
          disabled: false,
          triggerStatusNames: ['Ready for development'],
          triggerWorkItemTypeIds: [],
        });
      });

      it('passes the type IDs of the work item condition', async () => {
        await findConditions().vm.$emit('update:filter', {
          work_item: {
            rules: [
              ...ruleMetFilter.work_item.rules,
              { field: 'work_item_type_id', operator: 'in', value: [5] },
            ],
          },
        });

        expect(findOnFinishSettings().props()).toMatchObject({
          disabled: false,
          triggerWorkItemTypeIds: [5],
        });
      });

      it('submits the settings the section reports', async () => {
        await findOnFinishSettings().vm.$emit('update:status-on-finish', 'Done');
        await findOnFinishSettings().vm.$emit('update:ready-merge-requests-on-finish', false);

        expect(await submit()).toMatchObject({
          statusOnFinish: 'Done',
          readyMergeRequestsOnFinish: false,
        });
      });

      // The conditions panel also drops the work_item filter key; keeping it here pins the
      // event type check on its own.
      it('clears the settings at once after the work item event type is removed', async () => {
        await findConditions().vm.$emit(
          'update:event-types',
          toStringValues([FLOW_TRIGGER_TYPES[0].valueInt]),
        );

        expect(findOnFinishSettings().exists()).toBe(false);
        expect(await submit()).toMatchObject({
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        });
      });

      // Must keep one component instance: a fresh wrapper with the broken rule would
      // pass whether or not the watcher exists.
      it.each`
        name                          | filter
        ${'adding Created'}           | ${statusChangedFilter(['created', 'status_changed'])}
        ${'clearing the last status'} | ${statusChangedFilter(['status_changed'])}
      `('clears the settings at once after $name', async ({ filter }) => {
        await findConditions().vm.$emit('update:filter', filter);

        expect(findOnFinishSettings().props()).toMatchObject({
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
          disabled: true,
        });
        expect(await submit()).toMatchObject({
          statusOnFinish: null,
          readyMergeRequestsOnFinish: false,
        });
      });
    });
  });

  describe('in a group namespace', () => {
    const groupConsumerId = 'gid://gitlab/Ai::Catalog::ItemConsumer/50';

    const buildGroupCatalogItem = (overrides = {}) => ({
      id: groupConsumerId,
      name: 'Group flow',
      isExternalAgent: false,
      acceptsTriggerGoal: true,
      foundational: false,
      serviceAccountId: 'gid://gitlab/User/99',
      ...overrides,
    });

    const createGroupWrapper = ({ props = {}, provide = {} } = {}) =>
      createWrapper(
        {
          projectPath: undefined,
          projectId: undefined,
          mode: 'edit',
          groupCatalogItem: buildGroupCatalogItem(),
          initialValues: buildInitialValues({
            description: 'Group trigger',
            eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt],
            aiCatalogItemConsumer: { id: groupConsumerId, name: 'Group flow' },
          }),
          ...props,
        },
        { isGroupNamespace: true, ...provide },
      );

    describe('when the group flow is Duo Developer', () => {
      beforeEach(async () => {
        await createGroupWrapper({
          props: {
            groupCatalogItem: buildGroupCatalogItem({ foundationalFlowReference: 'developer/v1' }),
          },
        });
      });

      it('passes its flow to the conditions', () => {
        expect(findConditions().props('foundationalFlowReference')).toBe('developer/v1');
      });
    });

    it('does not query project catalog items or service account roles', async () => {
      await createGroupWrapper();

      expect(catalogFlowsHandler).not.toHaveBeenCalled();
      expect(serviceAccountRolesHandler).not.toHaveBeenCalled();
    });

    it('hides the configuration source toggle', async () => {
      await createGroupWrapper();

      expect(findConfigModeRadio().exists()).toBe(false);
      expect(findConfigPathInput().exists()).toBe(false);
      expect(findUserSelect().exists()).toBe(false);
    });

    it('shows the group flow as the only, selected and locked target', async () => {
      await createGroupWrapper();

      expect(findFlowSelect().props()).toMatchObject({
        items: [{ value: groupConsumerId, text: 'Group flow' }],
        selected: groupConsumerId,
        toggleText: 'Group flow',
        disabled: true,
      });
    });

    it('stays in catalog mode when the trigger has a config path and no consumer', async () => {
      await createGroupWrapper({
        props: {
          initialValues: buildInitialValues({ configPath: 'some/path.yml' }),
        },
      });

      expect(findFlowSelect().exists()).toBe(true);
      expect(findConfigPathInput().exists()).toBe(false);
    });

    it('stays in catalog mode without third-party flow abilities', async () => {
      await createGroupWrapper({
        provide: { glAbilities: { readAiCatalogFlow: true } },
      });

      expect(findFlowSelect().exists()).toBe(true);
      expect(findConfigModeRadio().exists()).toBe(false);
    });

    it('does not show a project role for the service account', async () => {
      await createGroupWrapper();

      expect(findServiceAccountRole().exists()).toBe(false);
      expect(findConditions().props('serviceAccountRole')).toBeNull();
    });

    describe('goal support', () => {
      it('is on when the group flow accepts a trigger goal', async () => {
        await createGroupWrapper();

        expect(findConditions().props('goalSupported')).toBe(true);
        expect(findConditions().props('goalHelpVisible')).toBe(true);
      });

      it('is off when the group flow refuses a trigger goal', async () => {
        await createGroupWrapper({
          props: { groupCatalogItem: buildGroupCatalogItem({ acceptsTriggerGoal: false }) },
        });

        expect(findConditions().props('goalSupported')).toBe(false);
      });

      it('hides the help text for a foundational group flow', async () => {
        await createGroupWrapper({
          props: { groupCatalogItem: buildGroupCatalogItem({ foundational: true }) },
        });

        expect(findConditions().props('goalHelpVisible')).toBe(false);
      });
    });

    it('marks schedules unsupported, even for a catalog flow', async () => {
      await createGroupWrapper();

      expect(findConditions().props('scheduleSupported')).toBe(false);
    });

    it('submits the group consumer without a config path or service account', async () => {
      await createGroupWrapper();

      await findDescription().vm.$emit('input', 'Updated description');
      await findForm().vm.$emit('submit', { preventDefault: () => {} });

      expect(wrapper.emitted('submit')).toEqual([
        [
          {
            configPath: null,
            description: 'Updated description',
            eventTypes: [FLOW_TRIGGER_TYPES[0].valueInt],
            userId: null,
            aiCatalogItemConsumerId: groupConsumerId,
            filter: {},
            goals: {},
            statusOnFinish: null,
            readyMergeRequestsOnFinish: false,
          },
        ],
      ]);
    });
  });
});
