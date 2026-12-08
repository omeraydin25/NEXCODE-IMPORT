import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton, GlModal } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { EMPTY_CATALOGS } from 'ee/policy_store/utils';
import { ACTIONS } from 'ee/policy_store/catalog/actions';
import { RULES } from 'ee/policy_store/catalog/rules';
import { TRIGGERS } from 'ee/policy_store/catalog/triggers';
import getPolicyStoreCatalogs from 'ee/policy_store/graphql/get_policy_store_catalogs.query.graphql';
import getGroupPolicyStoreCatalogs from 'ee/policy_store/graphql/get_group_policy_store_catalogs.query.graphql';
import StepWizard from 'ee/policy_store/components/editor/step_wizard.vue';
import BuildPolicyStep from 'ee/policy_store/components/editor/steps/build_policy_step.vue';
import ScopeStep from 'ee/policy_store/components/editor/steps/scope_step.vue';
import ReviewStep from 'ee/policy_store/components/editor/steps/review_step.vue';
import PolicyNameField from 'ee/policy_store/components/editor/policy_name_field.vue';
import WizardControls from 'ee/policy_store/components/editor/wizard_controls.vue';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const ORGANIZATION_GID = 'gid://gitlab/Organizations::Organization/42';

const catalogsResponse = ({
  triggers = [{ id: 'deployment_requested', name: 'Deployment', __typename: 'PolicyStoreTrigger' }],
  rules = [{ id: 'custom', name: 'Custom', __typename: 'PolicyStoreRule' }],
  actions = [{ id: 'block', name: 'Block', __typename: 'PolicyStoreAction' }],
  toolCallPresets = [],
} = {}) => ({
  data: {
    organization: {
      id: ORGANIZATION_GID,
      __typename: 'Organization',
      policyStore: { triggers, rules, actions, toolCallPresets, __typename: 'PolicyStore' },
    },
  },
});

describe('StepWizard', () => {
  let wrapper;
  let catalogsHandler;

  // Next refuses to leave a step whose required information is missing, so every
  // test that navigates forward starts from a policy the build step accepts.
  const completePolicy = {
    name: 'Prod gate',
    trigger_type: 'deployment_requested',
    rules: [{ type: 'custom', value: 'package governance' }],
  };
  const customRuleUpdate = {
    trigger: 'deployment_requested',
    triggerConfig: {},
    rules: ['custom'],
    ruleConfigs: {},
    actions: [],
    actionConfigs: {},
  };

  const createComponent = (propsData = {}, provide = {}) => {
    wrapper = shallowMountExtended(StepWizard, {
      propsData,
      apolloProvider: createMockApollo([[getPolicyStoreCatalogs, catalogsHandler]]),
      provide: { organizationId: '42', namespaceType: 'organization', ...provide },
    });
  };

  beforeEach(() => {
    catalogsHandler = jest.fn().mockResolvedValue(catalogsResponse());
  });

  const findNameField = () => wrapper.findComponent(PolicyNameField);
  const findControls = () => wrapper.findComponent(WizardControls);
  const findStepContent = () => wrapper.findByTestId('wizard-step-content');
  const findBuildStep = () => wrapper.findComponent(BuildPolicyStep);
  const findModal = () => wrapper.findComponent(GlModal);
  const findScopeStep = () => wrapper.findComponent(ScopeStep);
  const findButtonByText = (text) =>
    wrapper.findAllComponents(GlButton).wrappers.find((button) => button.text() === text);

  const stepStatuses = () =>
    findControls()
      .props('steps')
      .map(({ status }) => status);

  it('starts with an empty name for a new policy', () => {
    createComponent();

    expect(findNameField().props('name')).toBe('');
  });

  it('seeds name and description from an existing policy', () => {
    createComponent({ policy: { name: 'My policy', description: 'Some description' } });

    expect(findNameField().props('name')).toBe('My policy');
    expect(findNameField().props('description')).toBe('Some description');
  });

  it('forwards the name error to the name field', () => {
    createComponent({ nameError: 'A policy with this name already exists.' });

    expect(findNameField().props('error')).toBe('A policy with this name already exists.');
  });

  it('emits name-update when the name is edited, so the error can be cleared', async () => {
    createComponent({ nameError: 'A policy with this name already exists.' });

    await findNameField().vm.$emit('update:name', 'Fresh name');

    expect(wrapper.emitted('name-update')).toHaveLength(1);
  });

  it('does not emit name-update when only the description is edited', async () => {
    createComponent({ nameError: 'A policy with this name already exists.' });

    await findNameField().vm.$emit('update:description', 'New description');

    expect(wrapper.emitted('name-update')).toBeUndefined();
  });

  it('renders the steps in order with the first step current', () => {
    createComponent();

    expect(
      findControls()
        .props('steps')
        .map(({ label }) => label),
    ).toEqual(['Build policy', 'Select scope', 'Review impact']);
    expect(stepStatuses()).toEqual(['current', 'upcoming', 'upcoming']);
    expect(findBuildStep().exists()).toBe(true);
  });

  it('marks only the last step as last, which ends the connector line', () => {
    createComponent();

    expect(
      findControls()
        .props('steps')
        .map(({ isLast }) => isLast),
    ).toEqual([false, false, true]);
  });

  it('completes a step once it has been passed', async () => {
    createComponent({ policy: completePolicy });

    await findButtonByText('Next').vm.$emit('click');

    expect(stepStatuses()).toEqual(['complete', 'current', 'upcoming']);
  });

  it('keeps the header above the content on every step', async () => {
    createComponent({ policy: completePolicy });

    expect(findNameField().exists()).toBe(true);
    expect(findControls().exists()).toBe(true);

    await findButtonByText('Next').vm.$emit('click');

    expect(findNameField().exists()).toBe(true);
    expect(findControls().exists()).toBe(true);
    expect(findBuildStep().exists()).toBe(false);
  });

  it('renders the scope step when advancing to it', async () => {
    createComponent({ policy: completePolicy });

    expect(findScopeStep().exists()).toBe(false);

    await findButtonByText('Next').vm.$emit('click');

    expect(findScopeStep().exists()).toBe(true);
  });

  // The wizard always sends a mode, so its proposed default is what a new
  // policy saves as.
  it('renders the enforcement mode selector defaulting to Audit', () => {
    createComponent();

    expect(findControls().props('mode')).toBe('audit');
  });

  it('keeps the mode of a policy being edited instead of the default', () => {
    createComponent({ policy: { mode: 'enforce' } });

    expect(findControls().props('mode')).toBe('enforce');
  });

  it('queries the catalogs for the organization once and passes them to the steps', async () => {
    createComponent({ policy: completePolicy });
    await waitForPromises();

    expect(catalogsHandler).toHaveBeenCalledTimes(1);
    expect(catalogsHandler).toHaveBeenCalledWith({ id: ORGANIZATION_GID });

    const catalogs = {
      triggers: [TRIGGERS.find(({ id }) => id === 'deployment_requested')],
      rules: [RULES.find(({ id }) => id === 'custom')],
      actions: [ACTIONS.find(({ id }) => id === 'block')],
      toolCallPresets: [],
    };
    expect(findBuildStep().props('catalogs')).toEqual(catalogs);

    await findButtonByText('Next').vm.$emit('click');
    await findButtonByText('Next').vm.$emit('click');

    expect(wrapper.findComponent(ReviewStep).props('catalogs')).toEqual(catalogs);
  });

  it('marks the catalogs as loading while the query is in flight and disables Next', async () => {
    catalogsHandler = jest.fn().mockReturnValue(new Promise(() => {}));

    createComponent({ policy: completePolicy });

    // First render, before any tick: a late-arriving loading state would
    // flash the empty state instead of the skeleton.
    expect(findBuildStep().props('catalogsLoading')).toBe(true);

    await nextTick();

    expect(findBuildStep().props('catalogsLoading')).toBe(true);
    expect(findBuildStep().props('catalogs')).toBe(EMPTY_CATALOGS);
    expect(findButtonByText('Next').props('disabled')).toBe(true);
  });

  it('ends the loading state and enables Next once the query resolves', async () => {
    createComponent({ policy: completePolicy });
    await waitForPromises();

    expect(findBuildStep().props('catalogsLoading')).toBe(false);
    expect(findBuildStep().props('failedCatalogs')).toEqual([]);
    expect(findButtonByText('Next').props('disabled')).toBe(false);
  });

  it('passes the failing catalogs alongside the partial results', async () => {
    catalogsHandler = jest.fn().mockResolvedValue(catalogsResponse({ triggers: [] }));

    createComponent();
    await waitForPromises();

    expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers']);
    expect(findBuildStep().props('catalogs')).toEqual({
      triggers: [],
      rules: [RULES.find(({ id }) => id === 'custom')],
      actions: [ACTIONS.find(({ id }) => id === 'block')],
      toolCallPresets: [],
    });
    expect(findBuildStep().props('catalogsLoading')).toBe(false);
  });

  it('treats a query error as all catalogs failing and reports it', async () => {
    catalogsHandler = jest.fn().mockRejectedValue(new Error('request failed'));

    createComponent();
    await waitForPromises();

    expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers', 'rules', 'actions']);
    expect(findBuildStep().props('catalogs')).toEqual(EMPTY_CATALOGS);
    expect(findBuildStep().props('catalogsLoading')).toBe(false);
    expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error), {
      tags: { policyStoreCatalog: 'all' },
    });
  });

  it('fails every catalog when the organization is not accessible', async () => {
    catalogsHandler = jest.fn().mockResolvedValue({ data: { organization: null } });

    createComponent();
    await waitForPromises();

    expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers', 'rules', 'actions']);
    expect(findBuildStep().props('catalogs')).toEqual(EMPTY_CATALOGS);
    expect(findBuildStep().props('catalogsLoading')).toBe(false);
  });

  describe('without an organization id', () => {
    beforeEach(() => {
      createComponent({}, { organizationId: '', namespaceType: 'organization' });
    });

    it('never queries the catalogs', async () => {
      await waitForPromises();

      expect(catalogsHandler).not.toHaveBeenCalled();
    });

    it('starts settled with every catalog failed instead of loading forever', () => {
      expect(findBuildStep().props('catalogsLoading')).toBe(false);
      expect(findBuildStep().props('catalogs')).toBe(EMPTY_CATALOGS);
      expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers', 'rules', 'actions']);
    });
  });

  it('goes back to the previous step when Back is clicked', async () => {
    createComponent({ policy: completePolicy });

    await findButtonByText('Next').vm.$emit('click');
    await findButtonByText('Back').vm.$emit('click');

    expect(findBuildStep().exists()).toBe(true);
  });

  describe('step gating', () => {
    const reachability = () =>
      findControls()
        .props('steps')
        .map(({ reachable }) => reachable);

    it('disables Next until the build step has a name, a trigger and a rule', async () => {
      createComponent();
      await waitForPromises();

      expect(findButtonByText('Next').props('disabled')).toBe(true);

      await findNameField().vm.$emit('update:name', 'Prod gate');
      await findBuildStep().vm.$emit('update', customRuleUpdate);

      expect(findButtonByText('Next').props('disabled')).toBe(false);
    });

    it('stays on the build step when Next fires while it is incomplete', async () => {
      createComponent();

      await findButtonByText('Next').vm.$emit('click');

      expect(findBuildStep().exists()).toBe(true);
    });

    it('disables Next on the scope step until a specific scope names a project', async () => {
      createComponent({ policy: completePolicy });
      await waitForPromises();
      await findButtonByText('Next').vm.$emit('click');

      await findScopeStep().vm.$emit('update', { mode: 'specific', projects: [] });

      expect(findButtonByText('Next').props('disabled')).toBe(true);

      await findScopeStep().vm.$emit('update', {
        mode: 'specific',
        projects: [{ id: 'gid://gitlab/Project/1' }],
      });

      expect(findButtonByText('Next').props('disabled')).toBe(false);
    });

    it('disables Next on the scope step when the shared name is cleared', async () => {
      createComponent({ policy: completePolicy });
      await waitForPromises();
      await findButtonByText('Next').vm.$emit('click');

      await findNameField().vm.$emit('update:name', '');

      expect(findButtonByText('Next').props('disabled')).toBe(true);
      expect(reachability()).toEqual([true, true, false]);
    });

    it('offers no step beyond the current one while the current one is incomplete', () => {
      createComponent();

      expect(reachability()).toEqual([true, false, false]);
    });

    it('offers every step once the earlier ones are complete', async () => {
      createComponent({ policy: completePolicy });
      await waitForPromises();

      expect(reachability()).toEqual([true, true, true]);
    });

    it('jumps forward to a step selected from the stepper', async () => {
      createComponent({ policy: completePolicy });
      await waitForPromises();

      await findControls().vm.$emit('select-step', 2);

      expect(wrapper.findComponent(ReviewStep).exists()).toBe(true);
    });

    it('goes back to an earlier step selected from the stepper', async () => {
      createComponent({ policy: completePolicy });
      await findButtonByText('Next').vm.$emit('click');

      await findControls().vm.$emit('select-step', 0);

      expect(findBuildStep().exists()).toBe(true);
    });

    it('ignores a step that cannot be reached yet', async () => {
      createComponent();

      await findControls().vm.$emit('select-step', 2);

      expect(findBuildStep().exists()).toBe(true);
    });
  });

  describe('build step', () => {
    it('renders the build step rather than a placeholder for the first step', () => {
      createComponent();

      expect(findBuildStep().exists()).toBe(true);
      expect(findStepContent().text()).not.toContain('coming soon');
    });

    it('starts with empty policy data for a new policy', () => {
      createComponent();

      expect(findBuildStep().props('policyData')).toEqual({
        trigger: null,
        triggerConfig: {},
        rules: [],
        ruleConfigs: {},
        actions: [],
        actionConfigs: {},
      });
    });

    it('seeds policy data from an existing policy', () => {
      createComponent({
        policy: {
          name: 'Prod gate',
          trigger_type: 'deployment_requested',
          rules: [{ type: 'custom', value: 'package governance' }],
          actions: [{ type: 'block' }],
        },
      });

      expect(findBuildStep().props('policyData')).toMatchObject({
        trigger: 'deployment_requested',
        rules: ['custom'],
        ruleConfigs: { custom: { policy: 'package governance' } },
        actions: ['block'],
      });
    });

    it('keeps policy data when navigating away and back', async () => {
      createComponent({ policy: { name: 'Prod gate' } });

      findBuildStep().vm.$emit('update', customRuleUpdate);
      await findButtonByText('Next').vm.$emit('click');
      await findButtonByText('Back').vm.$emit('click');

      expect(findBuildStep().props('policyData')).toMatchObject({
        trigger: 'deployment_requested',
        rules: ['custom'],
      });
    });

    it('reveals nothing on a rule the author is still filling in', () => {
      createComponent();

      expect(findBuildStep().props('revealedEntryIds')).toEqual([]);
    });

    // Stepping forward is the moment the author claims the build step is done, so the
    // rules selected by then are the ones that may complain on return.
    it('reveals the rules selected once the author steps past the build step', async () => {
      createComponent({ policy: { name: 'Prod gate' } });

      findBuildStep().vm.$emit('update', customRuleUpdate);
      await findButtonByText('Next').vm.$emit('click');
      await findButtonByText('Back').vm.$emit('click');

      expect(findBuildStep().props('revealedEntryIds')).toEqual(['custom']);
    });

    it('drops the revealed mark when a rule is removed, so re-adding it opens neutral', async () => {
      createComponent({ policy: { name: 'Prod gate' } });

      findBuildStep().vm.$emit('update', customRuleUpdate);
      await findButtonByText('Next').vm.$emit('click');
      await findButtonByText('Back').vm.$emit('click');

      findBuildStep().vm.$emit('update', {
        trigger: 'deployment_requested',
        triggerConfig: {},
        rules: [],
        ruleConfigs: {},
        actions: [],
        actionConfigs: {},
      });
      await findBuildStep().vm.$emit('update', customRuleUpdate);

      expect(findBuildStep().props('revealedEntryIds')).toEqual([]);
    });
  });

  it('hides Back on the first step and Next on the last step', async () => {
    createComponent({ policy: completePolicy });

    expect(findButtonByText('Back')).toBeUndefined();

    await findButtonByText('Next').vm.$emit('click');
    await findButtonByText('Next').vm.$emit('click');

    expect(findButtonByText('Next')).toBeUndefined();
    expect(findButtonByText('Back')).toBeDefined();
  });

  it('renders the review step on the last step seeded with the policy name', async () => {
    createComponent({ policy: { ...completePolicy, name: 'My policy' } });

    expect(wrapper.findComponent(ReviewStep).exists()).toBe(false);

    await findButtonByText('Next').vm.$emit('click');
    await findButtonByText('Next').vm.$emit('click');

    expect(wrapper.findComponent(ReviewStep).props('policy').name).toBe('My policy');
  });

  it('passes the mode, scope, and Build step selections to the review step', async () => {
    createComponent({
      policy: {
        name: 'My policy',
        mode: 'warn',
        policy_scope: { projects: { including: [1] } },
        trigger_type: 'deployment_requested',
        rules: [{ type: 'custom', value: 'package x' }],
        actions: [{ type: 'block' }],
      },
    });

    await findButtonByText('Next').vm.$emit('click');
    await findButtonByText('Next').vm.$emit('click');

    expect(wrapper.findComponent(ReviewStep).props('policy')).toMatchObject({
      mode: 'warn',
      scope: { mode: 'specific', projects: [{ id: 'gid://gitlab/Project/1' }] },
      trigger: 'deployment_requested',
      rules: ['custom'],
      actions: ['block'],
    });
  });

  describe('save button', () => {
    const findSaveButton = () => wrapper.findComponentByTestId('save-policy-button');
    const savablePolicy = completePolicy;

    const goToLastStep = async () => {
      await findButtonByText('Next').vm.$emit('click');
      await findButtonByText('Next').vm.$emit('click');
    };

    it('does not render before the last step', () => {
      createComponent();

      expect(findSaveButton().exists()).toBe(false);
    });

    // The name lives in the shared header, so it can be emptied again after the
    // build step was left with one.
    it('is disabled once the name is cleared from the header', async () => {
      createComponent({ policy: savablePolicy });
      await goToLastStep();

      await findNameField().vm.$emit('update:name', '  ');

      expect(findSaveButton().props('disabled')).toBe(true);
    });

    it('is enabled once the policy has a name, a trigger and a rule', async () => {
      createComponent({ policy: savablePolicy });
      await goToLastStep();

      expect(findSaveButton().props('disabled')).toBe(false);
    });

    it('is disabled while a selected rule is missing its required config', async () => {
      createComponent({
        policy: { ...savablePolicy, rules: [{ type: 'custom', value: '' }] },
      });
      await goToLastStep();

      expect(findSaveButton().props('disabled')).toBe(true);
      expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([
        'Custom Rule (Rego) is missing Rego policy definition.',
      ]);
    });

    it('is disabled while an environment rule names neither environments nor tiers', async () => {
      createComponent({
        policy: { ...savablePolicy, rules: [{ type: 'environment', value: {} }] },
      });
      await goToLastStep();

      expect(findSaveButton().props('disabled')).toBe(true);
      expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([
        'Environment State needs at least one of: Environment names, Environment tiers.',
      ]);
    });

    it('is disabled while a selected action is missing the rule it reads its config from', async () => {
      createComponent({
        policy: {
          ...savablePolicy,
          trigger_type: 'project.after_create',
          actions: [{ type: 'set_setting' }],
        },
      });
      await goToLastStep();

      expect(findSaveButton().props('disabled')).toBe(true);
      expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([
        'Set project setting needs the Setting validation rule to supply its configuration.',
      ]);
    });

    it('is enabled once that action has its rule', async () => {
      createComponent({
        policy: {
          ...savablePolicy,
          trigger_type: 'project.after_create',
          actions: [{ type: 'set_setting' }],
          rules: [
            { type: 'setting_validation', value: { setting: 'visibility', value: 'private' } },
          ],
        },
      });
      await goToLastStep();

      expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([]);
      expect(findSaveButton().props('disabled')).toBe(false);
    });

    // The picker refuses this pairing, but a policy loaded from the API can already hold it.
    it('is disabled while a selected action cannot answer the trigger', async () => {
      createComponent({
        policy: {
          ...savablePolicy,
          trigger_type: 'project.after_create',
          actions: [{ type: 'block' }],
        },
      });
      await goToLastStep();

      expect(findSaveButton().props('disabled')).toBe(true);
      expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([
        'Block is not available with Project created, which runs after the change: there is nothing left to stop.',
      ]);
    });

    it('emits save with everything the wizard edits', async () => {
      createComponent({ policy: savablePolicy });
      await goToLastStep();

      findSaveButton().vm.$emit('click');

      expect(wrapper.emitted('save')).toEqual([
        [
          {
            name: 'Prod gate',
            description: '',
            mode: 'audit',
            scope: { mode: 'all', projects: [] },
            scopeChanged: false,
            policyData: expect.objectContaining({
              trigger: 'deployment_requested',
              rules: ['custom'],
            }),
            toolCallPresets: [],
          },
        ],
      ]);
    });

    describe('with the AI agent tool call trigger', () => {
      const toolCallPolicy = {
        name: 'No publishing',
        mode: 'warn',
        trigger_type: 'ai_agent.before_tool_call',
        rules: [
          {
            type: 'ai_tool_call_control',
            value: {
              target: 'command',
              blocked_patterns: ['npm\\s+publish'],
              preset_id: 'command_publish_artifacts',
            },
          },
        ],
        actions: [{ type: 'ask_user', value: { message: 'Publish?' } }],
      };

      it('hides the mode picker', async () => {
        createComponent({ policy: toolCallPolicy });
        await waitForPromises();

        expect(wrapper.findComponent(WizardControls).props()).toMatchObject({
          mode: 'enforce',
          modeSelectable: false,
        });
      });

      it('saves in enforce mode whatever mode was stored', async () => {
        createComponent({ policy: toolCallPolicy });
        await goToLastStep();

        findSaveButton().vm.$emit('click');

        expect(wrapper.emitted('save')[0][0].mode).toBe('enforce');
      });

      it('blocks saving a rule the trigger cannot evaluate', async () => {
        createComponent({
          policy: {
            ...toolCallPolicy,
            rules: [
              ...toolCallPolicy.rules,
              { type: 'setting_validation', value: { setting: 'visibility', value: 'private' } },
            ],
          },
        });
        await goToLastStep();

        expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toContain(
          'Setting validation is not available with AI agent tool call requested.',
        );
      });

      describe('with presets from the catalog', () => {
        const preset = ({ id, name, action, message }) => ({
          id,
          name,
          description: '',
          target: 'file',
          value: { target: 'file', operations: ['any'], path_patterns: [id] },
          action,
          message,
          __typename: 'PolicyStoreToolCallPreset',
        });

        beforeEach(() => {
          catalogsHandler.mockResolvedValue(
            catalogsResponse({
              toolCallPresets: [
                preset({
                  id: 'keys',
                  name: 'Private keys',
                  action: 'block',
                  message: 'Keys are blocked.',
                }),
                preset({
                  id: 'ci',
                  name: 'CI definitions',
                  action: 'ask_user',
                  message: 'Change CI?',
                }),
              ],
            }),
          );
        });

        const pickPresets = (presets, actionConfigs = {}, actions = ['ask_user']) =>
          findBuildStep().vm.$emit('update', {
            trigger: 'ai_agent.before_tool_call',
            triggerConfig: {},
            rules: ['ai_tool_call_control'],
            ruleConfigs: { ai_tool_call_control: { presets } },
            actions,
            actionConfigs,
          });

        it('blocks saving presets whose default action differs from the selected action', async () => {
          createComponent({ policy: toolCallPolicy });
          await waitForPromises();
          await pickPresets(['keys', 'ci']);
          await goToLastStep();

          expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toContain(
            'This built-in rule defaults to an action other than Ask user: Private keys. Move it to another policy or change the action.',
          );
        });

        it('ignores presets left behind after switching to another trigger', async () => {
          createComponent({ policy: toolCallPolicy });
          await waitForPromises();
          await pickPresets(['ci'], { block: { message: 'No.' } }, ['block']);
          await findBuildStep().vm.$emit('update', {
            trigger: 'deployment_requested',
            triggerConfig: {},
            rules: ['custom'],
            ruleConfigs: {
              custom: { policy: 'package governance' },
              ai_tool_call_control: { presets: ['ci'] },
            },
            actions: ['block'],
            actionConfigs: { block: { message: 'No.' } },
          });
          await goToLastStep();

          expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toEqual([]);
        });

        it('prefills an empty action message from the first matching preset', async () => {
          createComponent({ policy: toolCallPolicy });
          await waitForPromises();
          await pickPresets(['keys', 'ci'], {
            ask_user: { message: '' },
          });

          expect(findBuildStep().props('policyData').actionConfigs).toEqual({
            ask_user: { message: 'Change CI?' },
          });
        });

        it('keeps a cleared action message empty while the picks stay the same', async () => {
          createComponent({ policy: toolCallPolicy });
          await waitForPromises();
          await pickPresets(['keys', 'ci'], { ask_user: { message: '' } });
          await pickPresets(['keys', 'ci'], { ask_user: { message: '' } });

          expect(findBuildStep().props('policyData').actionConfigs).toEqual({
            ask_user: { message: '' },
          });
        });
      });

      it('blocks saving when presets and custom patterns fan out past the rule limit', async () => {
        const presetRule = (id) => ({
          type: 'ai_tool_call_control',
          value: { target: 'command', blocked_patterns: [id], preset_id: id },
        });

        createComponent({
          policy: {
            ...toolCallPolicy,
            rules: [
              ...['a', 'b', 'c', 'd', 'e'].map((id) => presetRule(id)),
              { type: 'ai_tool_call_control', value: { target: 'mcp', server_patterns: ['^x$'] } },
            ],
          },
        });
        await goToLastStep();

        expect(wrapper.findComponent(ReviewStep).props('saveBlockers')).toContain(
          'This policy saves as 6 rules, but a policy can have at most 5. Remove some rules.',
        );
      });
    });

    it('reports the scope as changed once the Scope step is touched', async () => {
      createComponent({ policy: savablePolicy });
      await findButtonByText('Next').vm.$emit('click');

      await findScopeStep().vm.$emit('update', {
        mode: 'specific',
        projects: [{ id: 'gid://gitlab/Project/1' }],
      });
      await findButtonByText('Next').vm.$emit('click');

      findSaveButton().vm.$emit('click');

      expect(wrapper.emitted('save')[0][0]).toMatchObject({
        scopeChanged: true,
        scope: { mode: 'specific', projects: [{ id: 'gid://gitlab/Project/1' }] },
      });
    });

    it('shows as loading while the save is in flight', async () => {
      createComponent({ policy: savablePolicy, saving: true });
      await goToLastStep();

      expect(findSaveButton().props('loading')).toBe(true);
    });
  });

  it('emits cancel immediately when there are no unsaved changes', () => {
    createComponent();

    findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(false);
    expect(wrapper.emitted('cancel')).toHaveLength(1);
  });

  it('confirms before discarding when the name has changed', async () => {
    createComponent();

    await findNameField().vm.$emit('update:name', 'My new policy');
    await findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(true);
    expect(wrapper.emitted('cancel')).toBeUndefined();
  });

  it('emits cancel when the discard action is confirmed', async () => {
    createComponent();
    await findNameField().vm.$emit('update:name', 'My new policy');
    await findButtonByText('Cancel').vm.$emit('click');

    findModal().vm.$emit('primary');

    expect(wrapper.emitted('cancel')).toHaveLength(1);
  });

  describe('leaving the page with unsaved changes', () => {
    const dispatchBeforeUnload = () => {
      const event = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(event);
      return event;
    };

    it('prompts before unloading when there are unsaved changes', async () => {
      createComponent();
      await findNameField().vm.$emit('update:name', 'My new policy');

      expect(dispatchBeforeUnload().defaultPrevented).toBe(true);
    });

    it('does not prompt when nothing has changed', () => {
      createComponent();

      expect(dispatchBeforeUnload().defaultPrevented).toBe(false);
    });

    it('does not prompt while the save-triggered navigation is in flight', async () => {
      createComponent({ saving: true });
      await findNameField().vm.$emit('update:name', 'My new policy');

      expect(dispatchBeforeUnload().defaultPrevented).toBe(false);
    });

    it('does not prompt again after the discard was confirmed', async () => {
      createComponent();
      await findNameField().vm.$emit('update:name', 'My new policy');
      await findButtonByText('Cancel').vm.$emit('click');

      findModal().vm.$emit('primary');

      expect(dispatchBeforeUnload().defaultPrevented).toBe(false);
    });

    it('stops guarding once the wizard is destroyed', async () => {
      createComponent();
      await findNameField().vm.$emit('update:name', 'My new policy');

      wrapper.destroy();

      expect(dispatchBeforeUnload().defaultPrevented).toBe(false);
    });
  });

  it('leaves immediately when an existing policy is opened and left unchanged', () => {
    createComponent({ policy: { name: 'My policy', description: 'Some description' } });

    findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(false);
    expect(wrapper.emitted('cancel')).toHaveLength(1);
  });

  it('leaves immediately on cancel after only advancing a step', async () => {
    createComponent({ policy: completePolicy });
    await findButtonByText('Next').vm.$emit('click');

    findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(false);
    expect(wrapper.emitted('cancel')).toHaveLength(1);
  });

  it('confirms before discarding when the enforcement mode has changed', async () => {
    createComponent();

    await findControls().vm.$emit('select-mode', 'enforce');
    await findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(true);
    expect(wrapper.emitted('cancel')).toBeUndefined();
  });

  it('confirms before discarding when the scope has changed', async () => {
    createComponent({ policy: completePolicy });
    await findButtonByText('Next').vm.$emit('click');

    await findScopeStep().vm.$emit('update', { mode: 'specific', projects: [{ id: '1' }] });
    await findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(true);
    expect(wrapper.emitted('cancel')).toBeUndefined();
  });

  it('confirms before discarding when the Build step selections have changed', async () => {
    createComponent();

    await findBuildStep().vm.$emit('update', {
      trigger: null,
      triggerConfig: {},
      rules: ['custom'],
      ruleConfigs: {},
      actions: [],
      actionConfigs: {},
    });
    await findButtonByText('Cancel').vm.$emit('click');

    expect(findModal().props('visible')).toBe(true);
    expect(wrapper.emitted('cancel')).toBeUndefined();
  });

  describe('in group context', () => {
    const groupCatalogsResponse = ({
      triggers = [
        { id: 'deployment_requested', name: 'Deployment', __typename: 'PolicyStoreTrigger' },
      ],
      rules = [{ id: 'custom', name: 'Custom', __typename: 'PolicyStoreRule' }],
      actions = [{ id: 'block', name: 'Block', __typename: 'PolicyStoreAction' }],
      toolCallPresets = [],
    } = {}) => ({
      data: {
        group: {
          id: 'gid://gitlab/Group/123',
          __typename: 'Group',
          policyStore: { triggers, rules, actions, toolCallPresets, __typename: 'PolicyStore' },
        },
      },
    });

    let groupCatalogsHandler;

    const createGroupComponent = (propsData = {}, provide = {}) => {
      wrapper = shallowMountExtended(StepWizard, {
        propsData,
        apolloProvider: createMockApollo([[getGroupPolicyStoreCatalogs, groupCatalogsHandler]]),
        provide: {
          namespaceType: 'group',
          namespacePath: 'my-org/my-group',
          organizationId: '',
          ...provide,
        },
      });
    };

    beforeEach(() => {
      groupCatalogsHandler = jest.fn().mockResolvedValue(groupCatalogsResponse());
    });

    it('queries the group catalogs with fullPath instead of organization id', async () => {
      createGroupComponent();
      await waitForPromises();

      expect(groupCatalogsHandler).toHaveBeenCalledTimes(1);
      expect(groupCatalogsHandler).toHaveBeenCalledWith({ fullPath: 'my-org/my-group' });
    });

    it('passes catalogs from the group response to the build step', async () => {
      createGroupComponent();
      await waitForPromises();

      const catalogs = {
        triggers: [TRIGGERS.find(({ id }) => id === 'deployment_requested')],
        rules: [RULES.find(({ id }) => id === 'custom')],
        actions: [ACTIONS.find(({ id }) => id === 'block')],
        toolCallPresets: [],
      };
      expect(findBuildStep().props('catalogs')).toEqual(catalogs);
    });

    it('fails every catalog when mounted without a namespacePath', () => {
      createGroupComponent({}, { namespacePath: '' });

      expect(findBuildStep().props('catalogsLoading')).toBe(false);
      expect(findBuildStep().props('catalogs')).toBe(EMPTY_CATALOGS);
      expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers', 'rules', 'actions']);
    });

    it('treats a query error as all catalogs failing', async () => {
      groupCatalogsHandler = jest.fn().mockRejectedValue(new Error('request failed'));

      createGroupComponent();
      await waitForPromises();

      expect(findBuildStep().props('failedCatalogs')).toEqual(['triggers', 'rules', 'actions']);
      expect(findBuildStep().props('catalogs')).toEqual(EMPTY_CATALOGS);
      expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error), {
        tags: { policyStoreCatalog: 'all' },
      });
    });
  });
});
