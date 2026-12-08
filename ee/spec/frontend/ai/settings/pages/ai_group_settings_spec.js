import { refreshCurrentPageWithAlerts, visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { shallowMount } from '@vue/test-utils';
import { nextTick } from 'vue';
import { updateGroupSettings } from 'ee/api/groups_api';
import { createAlert, VARIANT_INFO } from '~/alert';
import AiCommonSettings from 'ee/ai/settings/components/ai_common_settings.vue';
import AiGroupSettings from 'ee/ai/settings/pages/ai_group_settings.vue';
import DuoToolSettingsForm from 'ee/ai/settings/components/duo_tool_settings_form.vue';
import DuoGroupAdditionalContextSection from 'ee/ai/settings/readiness/components/duo_group_additional_context_section.vue';
import DuoWorkflowPromptInjectionForm from 'ee/ai/settings/components/duo_workflow_prompt_injection_form.vue';
import AiUsageDataCollectionForm from 'ee/ai/settings/components/ai_usage_data_collection_form.vue';
import AiCatalogRestrictedToGroupHierarchyForm from 'ee/ai/settings/components/ai_catalog_restricted_to_group_hierarchy_form.vue';
import DuoAuditEventStorageForm from 'ee/ai/settings/components/duo_audit_event_storage_form.vue';
import NetworkAccessSettings from 'ee/ai/settings/components/network_access_settings.vue';
import ExecutionEnvironmentSandboxForm from 'ee/ai/settings/components/execution_environment_sandbox_form.vue';
import DuoWebSearchForm from 'ee/ai/settings/components/duo_web_search_form.vue';
import DuoWorkflowFileAttachmentsForm from 'ee/ai/settings/components/duo_workflow_file_attachments_form.vue';
import waitForPromises from 'helpers/wait_for_promises';
import { stubComponent } from 'helpers/stub_component';
import { AVAILABILITY_OPTIONS } from 'ee/ai/settings/constants';
import { mockAgentStatuses, expectedFilteredAgentStatuses } from '../../mocks';

jest.mock('@gitlab/frontend-utils');
jest.mock('ee/api/groups_api');
jest.mock('~/alert');

let wrapper;

const createComponent = ({ provide = {}, stubs = {} } = {}) => {
  wrapper = shallowMount(AiGroupSettings, {
    stubs,
    propsData: {
      redirectPath: '/groups/test-group',
      updateId: '100',
    },
    provide: {
      duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_ON,
      onGeneralSettingsPage: false,
      duoWorkflowAvailable: true,
      duoWorkflowMcpAvailable: true,
      duoWorkflowMcpEnabled: false,
      aiUsageDataCollectionAvailable: true,
      aiUsageDataCollectionEnabled: false,
      aiCatalogRestrictedToGroupHierarchy: false,
      aiCatalogRestrictedToGroupHierarchyAvailable: true,
      aiAuditEventsStorageEnabled: false,
      promptInjectionProtectionLevel: 'interrupt',
      promptInjectionProtectionAvailable: true,
      initialWebSearchEnabled: false,
      webSearchAvailable: false,
      initialDuoWorkflowFileAttachmentsEnabled: false,
      duoWorkflowFileAttachmentsAvailable: false,
      initialMinimumAccessLevelExecuteAsync: 30,
      initialMinimumAccessLevelExecuteSync: 30,
      glFeatures: {},
      readinessCardEnabled: false,
      groupFullPath: 'test-group',
      includeRecommendedAllowedDomains: false,
      allowAllUnixSockets: false,
      allowProjectExtension: true,
      requireSandbox: false,
      requireSandboxAvailable: false,
      initialCodeReviewFlowConsentGiven: false,
      initialDuoAgentPlatformEnabled: false,
      foundationalAgentsDefaultEnabled: false,
      ...provide,
    },
  });
};

const findAiCommonSettings = () => wrapper.findComponent(AiCommonSettings);
const findDuoToolSettingsForm = () => wrapper.findComponent(DuoToolSettingsForm);
const findAdditionalContextSection = () => wrapper.findComponent(DuoGroupAdditionalContextSection);
const findDuoWorkflowPromptInjectionForm = () =>
  wrapper.findComponent(DuoWorkflowPromptInjectionForm);
const findAiUsageDataCollectionForm = () => wrapper.findComponent(AiUsageDataCollectionForm);
const findAiCatalogRestrictedToGroupHierarchyForm = () =>
  wrapper.findComponent(AiCatalogRestrictedToGroupHierarchyForm);
const findDuoAuditEventStorageForm = () => wrapper.findComponent(DuoAuditEventStorageForm);
const findNetworkAccessSettings = () => wrapper.findComponent(NetworkAccessSettings);
const findExecutionEnvironmentSandboxForm = () =>
  wrapper.findComponent(ExecutionEnvironmentSandboxForm);
const findDuoWebSearchForm = () => wrapper.findComponent(DuoWebSearchForm);
const webSearchOnProvide = { glFeatures: { dapWebSearch: true }, webSearchAvailable: true };
const findDuoWorkflowFileAttachmentsForm = () =>
  wrapper.findComponent(DuoWorkflowFileAttachmentsForm);
const duoWorkflowFileAttachmentsOnProvide = {
  glFeatures: { dapWebChatFileAttachments: true },
  duoWorkflowFileAttachmentsAvailable: true,
};
const emitSubmitNamespaceAccessRules = async (namespaceAccessRules) => {
  updateGroupSettings.mockResolvedValueOnce({});
  await findAiCommonSettings().vm.$emit('submit', {
    namespaceAccessRules,
  });
  await waitForPromises();
};

describe('AiGroupSettings', () => {
  describe('UI', () => {
    it('renders the component', () => {
      createComponent();
      expect(wrapper.exists()).toBe(true);
    });

    it.each`
      aiUsageDataCollectionAvailable | shouldRender
      ${true}                        | ${true}
      ${false}                       | ${false}
    `(
      'renders AiUsageDataCollectionForm component as $shouldRender when aiUsageDataCollectionAvailable is $aiUsageDataCollectionAvailable',
      ({ aiUsageDataCollectionAvailable, shouldRender }) => {
        createComponent({ provide: { aiUsageDataCollectionAvailable } });

        expect(findAiUsageDataCollectionForm().exists()).toBe(shouldRender);
      },
    );

    it.each`
      aiCatalogRestrictedToGroupHierarchyAvailable | shouldRender
      ${true}                                      | ${true}
      ${false}                                     | ${false}
    `(
      'renders AiCatalogRestrictedToGroupHierarchyForm as $shouldRender when aiCatalogRestrictedToGroupHierarchyAvailable is $aiCatalogRestrictedToGroupHierarchyAvailable',
      ({ aiCatalogRestrictedToGroupHierarchyAvailable, shouldRender }) => {
        createComponent({ provide: { aiCatalogRestrictedToGroupHierarchyAvailable } });

        expect(findAiCatalogRestrictedToGroupHierarchyForm().exists()).toBe(shouldRender);
      },
    );

    it('renders DuoAuditEventStorageForm', () => {
      createComponent();

      expect(findDuoAuditEventStorageForm().exists()).toBe(true);
    });

    it('renders DuoWorkflowPromptInjectionForm component when duoWorkflowAvailable is true', () => {
      createComponent({ provide: { duoWorkflowAvailable: true } });
      expect(findDuoWorkflowPromptInjectionForm().exists()).toBe(true);
    });

    it('does not render DuoWorkflowPromptInjectionForm component when both are unavailable', () => {
      createComponent({
        provide: { duoWorkflowAvailable: false, promptInjectionProtectionAvailable: false },
      });
      expect(findDuoWorkflowPromptInjectionForm().exists()).toBe(false);
    });

    it('renders DuoToolSettingsForm with only MCP when protection is unavailable', () => {
      createComponent({ provide: { promptInjectionProtectionAvailable: false } });
      expect(findDuoWorkflowPromptInjectionForm().exists()).toBe(true);
      expect(findDuoToolSettingsForm().props('showMcp')).toBe(true);
      expect(findDuoWorkflowPromptInjectionForm().props('showProtection')).toBe(false);
    });

    it('renders DuoWorkflowPromptInjectionForm with only protection when MCP is unavailable', () => {
      createComponent({ provide: { duoWorkflowAvailable: false, duoWorkflowMcpAvailable: false } });
      expect(findDuoWorkflowPromptInjectionForm().exists()).toBe(true);
      expect(findDuoToolSettingsForm().props('showMcp')).toBe(false);
      expect(findDuoWorkflowPromptInjectionForm().props('showProtection')).toBe(true);
    });

    it('passes correct props to DuoWorkflowPromptInjectionForm when rendered', () => {
      createComponent({ provide: { duoWorkflowAvailable: true } });
      expect(findDuoToolSettingsForm().props('isMcpEnabled')).toBe(false);
      expect(findDuoWorkflowPromptInjectionForm().props('promptInjectionProtectionLevel')).toBe(
        'interrupt',
      );
    });

    it.each`
      dapWebSearch | webSearchAvailable | shouldRender
      ${true}      | ${true}            | ${true}
      ${true}      | ${false}           | ${false}
      ${false}     | ${true}            | ${false}
      ${false}     | ${false}           | ${false}
    `(
      'renders DuoWebSearchForm as $shouldRender when dapWebSearch is $dapWebSearch and webSearchAvailable is $webSearchAvailable',
      ({ dapWebSearch, webSearchAvailable, shouldRender }) => {
        createComponent({ provide: { glFeatures: { dapWebSearch }, webSearchAvailable } });

        expect(findDuoWebSearchForm().exists()).toBe(shouldRender);
      },
    );

    it('disables the web search checkbox when Duo is never on', () => {
      createComponent({
        provide: { ...webSearchOnProvide, duoAvailability: AVAILABILITY_OPTIONS.NEVER_ON },
      });

      expect(findDuoWebSearchForm().props('disabledCheckbox')).toBe(true);
    });

    it.each`
      dapWebChatFileAttachments | duoWorkflowFileAttachmentsAvailable | shouldRender
      ${true}                   | ${true}                             | ${true}
      ${true}                   | ${false}                            | ${false}
      ${false}                  | ${true}                             | ${false}
    `(
      'renders DuoWorkflowFileAttachmentsForm as $shouldRender when the flag is $dapWebChatFileAttachments and duoWorkflowFileAttachmentsAvailable is $duoWorkflowFileAttachmentsAvailable',
      ({ dapWebChatFileAttachments, duoWorkflowFileAttachmentsAvailable, shouldRender }) => {
        createComponent({
          provide: {
            glFeatures: { dapWebChatFileAttachments },
            duoWorkflowFileAttachmentsAvailable,
          },
        });

        expect(findDuoWorkflowFileAttachmentsForm().exists()).toBe(shouldRender);
      },
    );

    it('initializes the file attachments checkbox from the injected value', () => {
      createComponent({
        provide: {
          ...duoWorkflowFileAttachmentsOnProvide,
          initialDuoWorkflowFileAttachmentsEnabled: true,
        },
      });

      expect(findDuoWorkflowFileAttachmentsForm().props('duoWorkflowFileAttachmentsEnabled')).toBe(
        true,
      );
    });

    it('passes hasFormChanged prop to AiCommonSettings', () => {
      createComponent();
      expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);
    });
  });

  describe('Additional context section', () => {
    it('is not rendered while the group readiness flag is off', () => {
      createComponent();

      expect(findAdditionalContextSection().exists()).toBe(false);
      expect(findDuoToolSettingsForm().props('showMcp')).toBe(true);
    });

    describe('when the readiness card is enabled', () => {
      beforeEach(() => {
        createComponent({ provide: { readinessCardEnabled: true } });
      });

      it('moves IDE access into the section and out of the tools form', () => {
        expect(findAdditionalContextSection().props()).toMatchObject({
          mcpAvailable: true,
          mcpEnabled: false,
        });
        expect(findDuoToolSettingsForm().props('showMcp')).toBe(false);
      });

      it('tracks IDE access changes made from the section', async () => {
        findAdditionalContextSection().vm.$emit('mcp-change', true);
        await nextTick();

        expect(findAdditionalContextSection().props('mcpEnabled')).toBe(true);
        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('passes the foundation state from the form to the section', () => {
        createComponent({
          provide: { readinessCardEnabled: true },
          stubs: {
            AiCommonSettings: stubComponent(AiCommonSettings, {
              template:
                '<div><slot name="ai-common-settings-additional-context" v-bind="{ foundationOn: false }"></slot></div>',
            }),
          },
        });

        expect(findAdditionalContextSection().props('foundationOn')).toBe(false);
      });
    });
  });

  describe('data initialization', () => {
    it('initializes duoWorkflowMcp from injected value', () => {
      createComponent({ provide: { duoWorkflowMcpEnabled: true } });
      expect(findDuoToolSettingsForm().props('isMcpEnabled')).toBe(true);
    });

    it('initializes aiUsageDataCollection from injected value', () => {
      createComponent({ provide: { aiUsageDataCollectionEnabled: true } });
      expect(wrapper.vm.aiUsageDataCollection).toBe(true);
    });

    it('initializes aiCatalogRestrictedToGroupHierarchyValue from injected value', () => {
      createComponent({ provide: { aiCatalogRestrictedToGroupHierarchy: true } });
      expect(wrapper.vm.aiCatalogRestrictedToGroupHierarchyValue).toBe(true);
    });

    it('initializes aiAuditEventsStorage from injected value', () => {
      createComponent({ provide: { aiAuditEventsStorageEnabled: true } });
      expect(wrapper.vm.aiAuditEventsStorage).toBe(true);
    });

    it('initializes promptInjectionProtection from injected value', () => {
      createComponent({ provide: { promptInjectionProtectionLevel: 'log_only' } });
      expect(findDuoWorkflowPromptInjectionForm().props('promptInjectionProtectionLevel')).toBe(
        'log_only',
      );
    });

    it('initializes webSearchEnabled from injected value', () => {
      createComponent({ provide: { ...webSearchOnProvide, initialWebSearchEnabled: true } });
      expect(findDuoWebSearchForm().props('webSearchEnabled')).toBe(true);
    });
  });

  describe('computed properties', () => {
    describe('hasFormChanged', () => {
      it('returns false when duoWorkflowMcp, aiUsageDataCollection, and promptInjectionProtection match injected values', () => {
        createComponent({
          provide: {
            duoWorkflowMcpEnabled: false,
            aiUsageDataCollectionEnabled: false,
            promptInjectionProtectionLevel: 'interrupt',
          },
        });
        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);
      });

      it('returns true when duoWorkflowMcp differs from injected value', async () => {
        createComponent({ provide: { duoWorkflowMcpEnabled: false } });
        findDuoToolSettingsForm().vm.$emit('mcp-change', true);
        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('returns true when aiUsageDataCollection differs from injected value', async () => {
        createComponent({ provide: { aiUsageDataCollectionEnabled: false } });
        findAiUsageDataCollectionForm().vm.$emit('change', true);

        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('returns true when aiCatalogRestrictedToGroupHierarchyValue differs from injected value', async () => {
        createComponent({ provide: { aiCatalogRestrictedToGroupHierarchy: false } });
        findAiCatalogRestrictedToGroupHierarchyForm().vm.$emit('change', true);

        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('returns true when aiAuditEventsStorage differs from injected value', async () => {
        createComponent({
          provide: { aiAuditEventsStorageEnabled: false },
        });
        findDuoAuditEventStorageForm().vm.$emit('change', true);

        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('returns true when promptInjectionProtection differs from injected value', async () => {
        createComponent({ provide: { promptInjectionProtectionLevel: 'interrupt' } });
        findDuoWorkflowPromptInjectionForm().vm.$emit('protection-level-change', 'log_only');

        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });

      it('returns true when webSearchEnabled differs from injected value', async () => {
        createComponent({ provide: webSearchOnProvide });
        findDuoWebSearchForm().vm.$emit('change', true);

        await nextTick();

        expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
      });
    });

    describe('showWorkflowSettingsForm', () => {
      it.each([
        {
          description: 'when duoWorkflowAvailable is true',
          provide: { duoWorkflowAvailable: true },
          shouldRender: true,
        },
        {
          description: 'when promptInjectionProtectionAvailable is true',
          provide: { promptInjectionProtectionAvailable: true },
          shouldRender: true,
        },
        {
          description: 'when both are unavailable',
          provide: { duoWorkflowAvailable: false, promptInjectionProtectionAvailable: false },
          shouldRender: false,
        },
      ])('$description', ({ provide, shouldRender }) => {
        createComponent({ provide });
        expect(findDuoWorkflowPromptInjectionForm().exists()).toBe(shouldRender);
      });
    });
  });

  describe('methods', () => {
    beforeEach(() => {
      createComponent();
    });

    describe('onDuoWorkflowMcpChanged', () => {
      describe('when mcp-change event is emitted', () => {
        it('updates duoWorkflowMcp value and marks form as changed', async () => {
          expect(findDuoToolSettingsForm().props('isMcpEnabled')).toBe(false);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);

          findDuoToolSettingsForm().vm.$emit('mcp-change', true);
          await nextTick();

          expect(findDuoToolSettingsForm().props('isMcpEnabled')).toBe(true);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });

    describe('onAiUsageDataCollectionChanged', () => {
      describe('when change event is emitted', () => {
        it('updates aiUsageDataCollection value and marks form as changed', async () => {
          expect(wrapper.vm.aiUsageDataCollection).toBe(false);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);

          findAiUsageDataCollectionForm().vm.$emit('change', true);
          await nextTick();

          expect(wrapper.vm.aiUsageDataCollection).toBe(true);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });

    describe('onAiCatalogRestrictedToGroupHierarchyChanged', () => {
      describe('when change event is emitted', () => {
        it('updates aiCatalogRestrictedToGroupHierarchyValue and marks form as changed', async () => {
          expect(wrapper.vm.aiCatalogRestrictedToGroupHierarchyValue).toBe(false);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);

          findAiCatalogRestrictedToGroupHierarchyForm().vm.$emit('change', true);
          await nextTick();

          expect(wrapper.vm.aiCatalogRestrictedToGroupHierarchyValue).toBe(true);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });

    describe('onAiAuditEventsStorageChanged', () => {
      describe('when change event is emitted', () => {
        it('updates aiAuditEventsStorage value and marks form as changed', async () => {
          createComponent();

          expect(wrapper.vm.aiAuditEventsStorage).toBe(false);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);

          findDuoAuditEventStorageForm().vm.$emit('change', true);
          await nextTick();

          expect(wrapper.vm.aiAuditEventsStorage).toBe(true);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });

    describe('onPromptInjectionProtectionChanged', () => {
      describe('when protection-level-change event is emitted', () => {
        it('updates promptInjectionProtection value and marks form as changed', async () => {
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);
          expect(findDuoWorkflowPromptInjectionForm().props('promptInjectionProtectionLevel')).toBe(
            'interrupt',
          );

          findDuoWorkflowPromptInjectionForm().vm.$emit('protection-level-change', 'log_only');
          await nextTick();

          expect(findDuoWorkflowPromptInjectionForm().props('promptInjectionProtectionLevel')).toBe(
            'log_only',
          );
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });

    it('passes the group path to the web search form', () => {
      createComponent({ provide: webSearchOnProvide });

      expect(findDuoWebSearchForm().props('groupFullPath')).toBe('test-group');
    });

    describe('onWebSearchChanged', () => {
      describe('when change event is emitted', () => {
        it('updates webSearchEnabled value and marks form as changed', async () => {
          createComponent({ provide: webSearchOnProvide });

          expect(findDuoWebSearchForm().props('webSearchEnabled')).toBe(false);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(false);

          findDuoWebSearchForm().vm.$emit('change', true);
          await nextTick();

          expect(findDuoWebSearchForm().props('webSearchEnabled')).toBe(true);
          expect(findAiCommonSettings().props('hasParentFormChanged')).toBe(true);
        });
      });
    });
  });

  describe('updateSettings', () => {
    it('sends duo_code_suggestions_availability when the setting changed', async () => {
      createComponent();
      updateGroupSettings.mockResolvedValue({});

      await findAiCommonSettings().vm.$emit('submit', { duoCodeSuggestionsAvailability: false });

      expect(updateGroupSettings).toHaveBeenCalledWith(
        '100',
        expect.objectContaining({ duo_code_suggestions_availability: false }),
      );
    });

    it('calls updateGroupSettings with correct parameters', async () => {
      createComponent();

      updateGroupSettings.mockResolvedValue({});
      await findAiCommonSettings().vm.$emit('submit', {
        duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
        experimentFeaturesEnabled: true,
        duoCoreFeaturesEnabled: true,
        promptCacheEnabled: true,
        duoRemoteFlowsAvailability: false,
        duoFoundationalFlowsAvailability: false,
        duoScheduledTriggersAvailability: false,
        duoCustomAgentsAvailability: true,
        duoCustomFlowsAvailability: true,
        duoExternalAgentsAvailability: true,
        foundationalAgentsEnabled: true,
        foundationalAgentsStatuses: mockAgentStatuses,
        selectedFoundationalFlowIds: [],
        duoAgentPlatformEnabled: true,
        namespaceAccessRules: [
          { throughNamespace: { id: 1, name: 'Group' }, features: ['duo_classic'] },
        ],
      });
      expect(updateGroupSettings).toHaveBeenCalledTimes(1);
      expect(updateGroupSettings).toHaveBeenCalledWith('100', {
        duo_availability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
        experiment_features_enabled: true,
        duo_core_features_enabled: true,
        model_prompt_cache_enabled: true,
        duo_remote_flows_availability: false,
        duo_foundational_flows_availability: false,
        duo_scheduled_automations_availability: false,
        duo_custom_agents_availability: true,
        duo_custom_flows_availability: true,
        duo_external_agents_availability: true,
        foundational_agents_statuses: expectedFilteredAgentStatuses,
        enabled_foundational_flows: [],
        ai_settings_attributes: {
          duo_agent_platform_enabled: true,
          foundational_agents_default_enabled: true,
        },
        duo_namespace_access_rules: [{ through_namespace: { id: 1 }, features: ['duo_classic'] }],
        duo_template_project_id: null,
        ai_audit_events_storage_enabled: false,
      });
    });

    it('sends a new agent that was left unchecked as opted out', async () => {
      createComponent();

      updateGroupSettings.mockResolvedValue({});
      await findAiCommonSettings().vm.$emit('submit', {
        duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
        experimentFeaturesEnabled: true,
        duoCoreFeaturesEnabled: true,
        promptCacheEnabled: true,
        duoRemoteFlowsAvailability: false,
        duoFoundationalFlowsAvailability: false,
        duoCustomAgentsAvailability: true,
        duoCustomFlowsAvailability: true,
        duoExternalAgentsAvailability: true,
        foundationalAgentsEnabled: true,
        foundationalAgentsStatuses: [
          { reference: 'fresh', enabled: null, isNew: true },
          { reference: 'planner', enabled: null },
          { reference: 'security', enabled: true },
        ],
        selectedFoundationalFlowIds: [],
        duoAgentPlatformEnabled: true,
        namespaceAccessRules: [],
      });

      expect(updateGroupSettings).toHaveBeenCalledWith(
        '100',
        expect.objectContaining({
          foundational_agents_statuses: [
            { reference: 'fresh', enabled: false, isNew: true },
            { reference: 'security', enabled: true },
          ],
        }),
      );
    });

    describe('ai_audit_events_storage_enabled', () => {
      it('includes ai_audit_events_storage_enabled in the API call', async () => {
        createComponent();

        updateGroupSettings.mockResolvedValue({});
        findDuoAuditEventStorageForm().vm.$emit('change', true);
        await nextTick();

        await findAiCommonSettings().vm.$emit('submit', {});

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_audit_events_storage_enabled: true,
          }),
        );
      });
    });

    describe('when the web search setting is unavailable', () => {
      it('omits web_search_enabled from the API call', async () => {
        createComponent({ provide: { glFeatures: { dapWebSearch: true } } });

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {});

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).not.toHaveProperty('web_search_enabled');
      });
    });

    describe('when the dapWebSearch feature flag is disabled', () => {
      it('omits web_search_enabled from the API call', async () => {
        createComponent({ provide: { webSearchAvailable: true } });

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {});

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).not.toHaveProperty('web_search_enabled');
      });
    });

    describe('when webSearchEnabled is changed', () => {
      it('includes the updated web_search_enabled value in the API call', async () => {
        createComponent({ provide: webSearchOnProvide });

        updateGroupSettings.mockResolvedValue({});
        findDuoWebSearchForm().vm.$emit('change', true);
        await nextTick();

        await findAiCommonSettings().vm.$emit('submit', {});

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({ web_search_enabled: true }),
          }),
        );
      });
    });

    describe('auto_model_routing_enabled', () => {
      beforeEach(() => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
      });

      it('is omitted when the setting is unchanged', async () => {
        await findAiCommonSettings().vm.$emit('submit', {});

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).not.toHaveProperty('auto_model_routing_enabled');
      });

      it('is sent in ai_settings_attributes when the setting changes', async () => {
        await findAiCommonSettings().vm.$emit('submit', { autoModelRoutingEnabled: false });

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).toMatchObject({ auto_model_routing_enabled: false });
      });
    });

    describe('when duoWorkflowFileAttachmentsEnabled is changed', () => {
      it('includes the updated duo_workflow_file_attachments_enabled value in the API call', async () => {
        createComponent({ provide: duoWorkflowFileAttachmentsOnProvide });

        updateGroupSettings.mockResolvedValue({});
        findDuoWorkflowFileAttachmentsForm().vm.$emit('change', true);
        await nextTick();

        await findAiCommonSettings().vm.$emit('submit', {});

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({
              duo_workflow_file_attachments_enabled: true,
            }),
          }),
        );
      });
    });

    describe('when duoWorkflowFileAttachmentsEnabled is unchanged', () => {
      it('omits duo_workflow_file_attachments_enabled from the API call', async () => {
        createComponent({ provide: duoWorkflowFileAttachmentsOnProvide });

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {});

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).not.toHaveProperty(
          'duo_workflow_file_attachments_enabled',
        );
      });
    });

    describe('when aiCatalogRestrictedToGroupHierarchyValue is changed', () => {
      beforeEach(async () => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
        findAiCatalogRestrictedToGroupHierarchyForm().vm.$emit('change', true);
        await nextTick();
      });

      it('includes the new value in ai_settings_attributes on API call', async () => {
        await findAiCommonSettings().vm.$emit('submit', {});

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({
              ai_catalog_restricted_to_group_hierarchy: true,
            }),
          }),
        );
      });
    });

    describe('when on general settings page', () => {
      it('calls updateApplicationSettings without namespace access rules', async () => {
        createComponent({ provide: { onGeneralSettingsPage: true } });

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {
          duo_namespace_access_rules: [{ through_namespace: { id: 1 }, features: ['duo_classic'] }],
        });
        await waitForPromises();

        expect(updateGroupSettings).toHaveBeenCalledTimes(1);
        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.not.objectContaining({
            duo_namespace_access_rules: expect.anything(),
          }),
        );
      });
    });

    describe('without namespace access rules', () => {
      it('does not include duo_namespace_access_rules when undefined', async () => {
        createComponent();

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', { namespaceAccessRules: undefined });
        await waitForPromises();

        expect(updateGroupSettings).toHaveBeenCalledTimes(1);
        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.not.objectContaining({
            duo_namespace_access_rules: expect.anything(),
          }),
        );
      });
    });

    describe('when duoWorkflowMcp is changed', () => {
      beforeEach(async () => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
        findDuoToolSettingsForm().vm.$emit('mcp-change', true);
        await nextTick();
      });

      it('includes updated duoWorkflowMcp value in API call', async () => {
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: true,
          duoCoreFeaturesEnabled: true,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            enabled_foundational_flows: [],
            ai_settings_attributes: {
              duo_workflow_mcp_enabled: true,
            },
          }),
        );
      });
    });

    describe('when promptInjectionProtection is changed', () => {
      beforeEach(async () => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
        findDuoWorkflowPromptInjectionForm().vm.$emit('protection-level-change', 'log_only');
        await nextTick();
      });

      it('includes updated promptInjectionProtection value in API call', async () => {
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: true,
          duoCoreFeaturesEnabled: true,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            enabled_foundational_flows: [],
            ai_settings_attributes: {
              prompt_injection_protection_level: 'log_only',
            },
          }),
        );
      });
    });

    describe('when aiUsageDataCollection is changed', () => {
      beforeEach(async () => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
        findAiUsageDataCollectionForm().vm.$emit('change', true);
        await nextTick();
      });

      it('includes updated aiUsageDataCollection value in API call', async () => {
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: true,
          duoCoreFeaturesEnabled: true,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          duoSastFpDetectionAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            enabled_foundational_flows: [],
            ai_settings_attributes: {
              ai_usage_data_collection_enabled: true,
            },
          }),
        );
      });
    });

    describe('with minimum access levels', () => {
      it('maps minimum access levels in ai_settings_attributes correctly', async () => {
        createComponent();

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {
          minimumAccessLevelExecuteSync: 40,
          minimumAccessLevelExecuteAsync: 40,
        });

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({
              minimum_access_level_execute: 40,
              minimum_access_level_execute_async: 40,
            }),
          }),
        );
      });

      it('converts "Everyone" option for minimum access levels execute sync correctly', async () => {
        createComponent();

        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {
          minimumAccessLevelExecuteSync: -1,
        });

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({
              minimum_access_level_execute: null,
            }),
          }),
        );
      });
    });

    describe('change gating of ai_settings_attributes', () => {
      const unchangedPayload = {
        duoAgentPlatformEnabled: false,
        foundationalAgentsEnabled: false,
        minimumAccessLevelExecuteSync: 30,
        minimumAccessLevelExecuteAsync: 30,
      };
      const submittedAiSettings = () => updateGroupSettings.mock.calls[0][1].ai_settings_attributes;

      beforeEach(() => {
        updateGroupSettings.mockResolvedValue({});
      });

      describe('when no AI setting has changed', () => {
        beforeEach(async () => {
          createComponent({ provide: webSearchOnProvide });
          await findAiCommonSettings().vm.$emit('submit', unchangedPayload);
        });

        it('submits no gated keys', () => {
          expect(Object.keys(submittedAiSettings())).toEqual([]);
        });
      });

      describe('when only duoAgentPlatformEnabled has changed', () => {
        beforeEach(async () => {
          createComponent();
          await findAiCommonSettings().vm.$emit('submit', {
            ...unchangedPayload,
            duoAgentPlatformEnabled: true,
          });
        });

        it('submits only duo_agent_platform_enabled', () => {
          expect(submittedAiSettings()).toEqual({ duo_agent_platform_enabled: true });
        });
      });

      describe('when only foundationalAgentsEnabled has changed', () => {
        beforeEach(async () => {
          createComponent();
          await findAiCommonSettings().vm.$emit('submit', {
            ...unchangedPayload,
            foundationalAgentsEnabled: true,
          });
        });

        it('submits only foundational_agents_default_enabled', () => {
          expect(submittedAiSettings()).toEqual({ foundational_agents_default_enabled: true });
        });
      });

      describe('when only aiCatalogRestrictedToGroupHierarchy has changed', () => {
        beforeEach(async () => {
          createComponent();
          findAiCatalogRestrictedToGroupHierarchyForm().vm.$emit('change', true);
          await nextTick();
          await findAiCommonSettings().vm.$emit('submit', unchangedPayload);
        });

        it('submits only ai_catalog_restricted_to_group_hierarchy', () => {
          expect(submittedAiSettings()).toEqual({ ai_catalog_restricted_to_group_hierarchy: true });
        });
      });

      describe('when duoWorkflowMcp has changed but duoWorkflowAvailable is false', () => {
        beforeEach(async () => {
          createComponent({ provide: { duoWorkflowAvailable: false } });
          findDuoToolSettingsForm().vm.$emit('mcp-change', true);
          await nextTick();
          await findAiCommonSettings().vm.$emit('submit', unchangedPayload);
        });

        it('omits duo_workflow_mcp_enabled', () => {
          expect(submittedAiSettings()).toEqual({});
        });
      });

      describe('when promptInjectionProtection has changed but protection is unavailable', () => {
        beforeEach(async () => {
          createComponent({ provide: { promptInjectionProtectionAvailable: false } });
          findDuoWorkflowPromptInjectionForm().vm.$emit('protection-level-change', 'log_only');
          await nextTick();
          await findAiCommonSettings().vm.$emit('submit', unchangedPayload);
        });

        it('omits prompt_injection_protection_level', () => {
          expect(submittedAiSettings()).toEqual({});
        });
      });
    });

    describe('when update succeeds', () => {
      beforeEach(async () => {
        createComponent();
        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: false,
          duoCoreFeaturesEnabled: false,
          promptCacheEnabled: false,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        await waitForPromises();
      });

      it('shows success message', () => {
        expect(visitUrlWithAlerts).toHaveBeenCalledWith(
          expect.any(String),
          expect.arrayContaining([
            expect.objectContaining({
              id: 'organization-group-successfully-updated',
              message: 'Group was successfully updated.',
              variant: VARIANT_INFO,
            }),
          ]),
        );
      });

      it('does not reload the page', () => {
        expect(refreshCurrentPageWithAlerts).not.toHaveBeenCalled();
      });
    });

    // The expanded SettingsBlock leaves its anchor in the URL, so navigating to
    // the same URL would only move the fragment and skip the reload.
    describe('when update succeeds on the general settings page', () => {
      beforeEach(async () => {
        createComponent({ provide: { onGeneralSettingsPage: true } });
        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {});
        await waitForPromises();
      });

      it('reloads the page with the success message instead of navigating', () => {
        expect(refreshCurrentPageWithAlerts).toHaveBeenCalledWith([
          expect.objectContaining({
            id: 'organization-group-successfully-updated',
            message: 'Group was successfully updated.',
            variant: VARIANT_INFO,
          }),
        ]);
        expect(visitUrlWithAlerts).not.toHaveBeenCalled();
      });
    });

    describe('when update fails', () => {
      beforeEach(async () => {
        createComponent();
        const error = new Error('API error');
        updateGroupSettings.mockRejectedValue(error);
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: false,
          duoCoreFeaturesEnabled: false,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        await waitForPromises();
      });

      it('shows error message', () => {
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'An error occurred while saving your settings. Reload the page to try again.',
            captureError: true,
            error: expect.any(Error),
          }),
        );
      });
    });

    describe('when update fails with a labelled field-level validation error', () => {
      beforeEach(async () => {
        createComponent();
        const error = {
          response: {
            data: {
              message: {
                'namespace_settings.lock_duo_external_agents_enabled': [
                  'cannot be changed because it is locked by an ancestor',
                ],
              },
            },
          },
        };
        updateGroupSettings.mockRejectedValue(error);
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: false,
          duoCoreFeaturesEnabled: false,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        await waitForPromises();
      });

      it('appends the field label and message to the error message', () => {
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message:
              'An error occurred while saving your settings. Reload the page to try again. ' +
              'Allow external agents cannot be changed because it is locked by an ancestor',
            captureError: true,
          }),
        );
      });
    });

    describe('when update fails with only an unlabelled field-level validation error', () => {
      beforeEach(async () => {
        createComponent();
        const error = {
          response: {
            data: {
              message: {
                some_internal_only_attribute: ['is invalid'],
              },
            },
          },
        };
        updateGroupSettings.mockRejectedValue(error);
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: false,
          duoCoreFeaturesEnabled: false,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
        await waitForPromises();
      });

      it('falls back to the plain error message', () => {
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'An error occurred while saving your settings. Reload the page to try again.',
            captureError: true,
          }),
        );
      });
    });

    describe('when on general settings section', () => {
      beforeEach(async () => {
        createComponent({ provide: { onGeneralSettingsPage: true } });
        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {
          duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experimentFeaturesEnabled: false,
          duoCoreFeaturesEnabled: true,
          promptCacheEnabled: true,
          duoRemoteFlowsAvailability: false,
          duoFoundationalFlowsAvailability: false,
          selectedFoundationalFlowIds: [],
        });
      });

      it('does not update duo core setting', () => {
        expect(updateGroupSettings).toHaveBeenCalledTimes(1);
        expect(updateGroupSettings).toHaveBeenCalledWith('100', {
          duo_availability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
          experiment_features_enabled: false,
          model_prompt_cache_enabled: true,
          duo_remote_flows_availability: false,
          duo_foundational_flows_availability: false,
          duo_custom_agents_availability: undefined,
          duo_custom_flows_availability: undefined,
          duo_external_agents_availability: undefined,
          enabled_foundational_flows: [],
          duo_template_project_id: null,
          ai_settings_attributes: {},
          ai_audit_events_storage_enabled: false,
        });
        expect(updateGroupSettings).not.toHaveBeenCalledWith(
          expect.anything(),
          expect.objectContaining({
            duo_core_features_enabled: expect.anything(),
          }),
        );
      });
    });

    describe('foundational flow selection', () => {
      describe('when selectedFoundationalFlowIds are provided', () => {
        beforeEach(async () => {
          createComponent();
          updateGroupSettings.mockResolvedValue({});
          await findAiCommonSettings().vm.$emit('submit', {
            duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF,
            experimentFeaturesEnabled: false,
            duoCoreFeaturesEnabled: false,
            promptCacheEnabled: false,
            duoRemoteFlowsAvailability: false,
            duoFoundationalFlowsAvailability: false,
            selectedFoundationalFlowIds: [1, 2, 3],
          });
        });

        it('passes selectedFoundationalFlowIds to API', () => {
          expect(updateGroupSettings).toHaveBeenCalledWith(
            '100',
            expect.objectContaining({
              enabled_foundational_flows: [1, 2, 3],
            }),
          );
        });
      });
    });

    describe('minimum access level conditional mutation', () => {
      describe('updateSettings mutation input', () => {
        beforeEach(() => {
          updateGroupSettings.mockClear();
        });

        it('excludes minimum_access_level_execute_async when unchanged', async () => {
          createComponent({
            provide: {
              initialMinimumAccessLevelExecuteSync: 30,
              initialMinimumAccessLevelExecuteAsync: 30,
            },
          });

          updateGroupSettings.mockResolvedValue({});
          await findAiCommonSettings().vm.$emit('submit', {
            minimumAccessLevelExecuteSync: 10,
            minimumAccessLevelExecuteAsync: 30,
          });

          const callArgs = updateGroupSettings.mock.calls[0][1];
          expect(callArgs.ai_settings_attributes.minimum_access_level_execute).toBe(10);
          expect(
            callArgs.ai_settings_attributes.minimum_access_level_execute_async,
          ).toBeUndefined();
        });

        it('excludes minimum_access_level_execute when unchanged', async () => {
          createComponent({
            provide: {
              initialMinimumAccessLevelExecuteSync: 30,
              initialMinimumAccessLevelExecuteAsync: 30,
            },
          });

          updateGroupSettings.mockResolvedValue({});
          await findAiCommonSettings().vm.$emit('submit', {
            minimumAccessLevelExecuteSync: 30,
            minimumAccessLevelExecuteAsync: 50,
          });

          const callArgs = updateGroupSettings.mock.calls[0][1];
          expect(callArgs.ai_settings_attributes.minimum_access_level_execute_async).toBe(50);
          expect(callArgs.ai_settings_attributes.minimum_access_level_execute).toBeUndefined();
        });

        it('excludes both fields when neither has changed', async () => {
          createComponent();

          updateGroupSettings.mockResolvedValue({});
          await findAiCommonSettings().vm.$emit('submit', {});

          const callArgs = updateGroupSettings.mock.calls[0][1];
          expect(callArgs.ai_settings_attributes.minimum_access_level_execute).toBeUndefined();
          expect(
            callArgs.ai_settings_attributes.minimum_access_level_execute_async,
          ).toBeUndefined();
        });
      });
    });
  });

  describe('formatNamespaceAccessRules', () => {
    beforeEach(() => {
      createComponent();
    });

    it('does not include duo_namespace_access_rules when undefined', async () => {
      await emitSubmitNamespaceAccessRules(undefined);

      expect(updateGroupSettings).toHaveBeenCalledWith(
        '100',
        expect.not.objectContaining({
          duo_namespace_access_rules: expect.anything(),
        }),
      );
    });

    it('correctly formats namespace access rules', async () => {
      await emitSubmitNamespaceAccessRules([
        {
          throughNamespace: { id: 1, name: 'Group A', fullPath: 'group-a' },
          features: ['duo_classic', 'duo_chat'],
        },
        {
          throughNamespace: { id: 2, name: 'Group B', fullPath: 'group-b' },
          features: ['duo_workflow'],
        },
      ]);

      expect(updateGroupSettings).toHaveBeenCalledWith(
        '100',
        expect.objectContaining({
          duo_namespace_access_rules: [
            { through_namespace: { id: 1 }, features: ['duo_classic', 'duo_chat'] },
            { through_namespace: { id: 2 }, features: ['duo_workflow'] },
          ],
        }),
      );
    });

    it('handles global rule with null throughNamespace correctly', async () => {
      await emitSubmitNamespaceAccessRules([
        {
          throughNamespace: null,
          features: ['duo_classic'],
        },
      ]);

      expect(updateGroupSettings).toHaveBeenCalledWith(
        '100',
        expect.objectContaining({
          duo_namespace_access_rules: [{ through_namespace: null, features: ['duo_classic'] }],
        }),
      );
    });
  });

  describe('NetworkAccessSettings', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders NetworkAccessSettings', () => {
      expect(findNetworkAccessSettings().exists()).toBe(true);
    });

    it('passes groupFullPath prop', () => {
      expect(findNetworkAccessSettings().props('groupFullPath')).toBe('test-group');
    });
  });

  describe('ExecutionEnvironmentSandboxForm', () => {
    describe('when the setting is unavailable', () => {
      beforeEach(() => {
        createComponent();
      });

      it('does not render the form', () => {
        expect(findExecutionEnvironmentSandboxForm().exists()).toBe(false);
      });
    });

    describe('when the setting is available', () => {
      beforeEach(() => {
        createComponent({ provide: { requireSandboxAvailable: true } });
      });

      it('renders the form with the current setting', () => {
        expect(findExecutionEnvironmentSandboxForm().props('requireSandbox')).toBe(false);
      });

      it('includes require_sandbox in the API call when it changes', async () => {
        updateGroupSettings.mockResolvedValue({});
        findExecutionEnvironmentSandboxForm().vm.$emit('change', true);
        await nextTick();

        await findAiCommonSettings().vm.$emit('submit', {});

        expect(updateGroupSettings).toHaveBeenCalledWith(
          '100',
          expect.objectContaining({
            ai_settings_attributes: expect.objectContaining({ require_sandbox: true }),
          }),
        );
      });

      it('omits require_sandbox from the API call when it is unchanged', async () => {
        updateGroupSettings.mockResolvedValue({});
        await findAiCommonSettings().vm.$emit('submit', {});

        const [, payload] = updateGroupSettings.mock.calls[0];

        expect(payload.ai_settings_attributes).not.toHaveProperty('require_sandbox');
      });
    });
  });
});
