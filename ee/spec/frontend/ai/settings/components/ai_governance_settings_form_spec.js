import { GlFormCheckbox, GlToggle } from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK, HTTP_STATUS_UNPROCESSABLE_ENTITY } from '~/lib/utils/http_status';
import { createAlert } from '~/alert';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import AiGovernanceSettingsForm from 'ee/ai/settings/components/ai_governance_settings_form.vue';
import DuoAuditEventStorageForm from 'ee/ai/settings/components/duo_audit_event_storage_form.vue';
import AiGovernanceSubSetting from 'ee/ai/settings/components/ai_governance_sub_setting.vue';

jest.mock('~/alert');

const updatePath = '/groups/my-group/-/settings/secure/ai_governance';

describe('AiGovernanceSettingsForm', () => {
  let wrapper;
  let mockAxios;

  const createComponent = ({ props = {}, storageCascadingSettings = {} } = {}) => {
    wrapper = shallowMountExtended(AiGovernanceSettingsForm, {
      propsData: {
        initialAiGovernanceEnabled: false,
        initialLockAiGovernanceEnabled: false,
        initialLockAiAuditEventsStorageEnabled: false,
        cascadingSettings: {},
        updatePath,
        ...props,
      },
      provide: {
        aiAuditEventsStorageEnabled: false,
        aiAuditEventsStorageCascadingSettings: storageCascadingSettings,
      },
      stubs: { GlToggle, GlFormCheckbox },
    });
  };

  const findToggle = () => wrapper.findComponent(GlToggle);
  const findCheckboxByTestId = (testId) =>
    wrapper
      .findAllComponents(GlFormCheckbox)
      .wrappers.find((checkbox) => checkbox.find(`[data-testid="${testId}"]`).exists()) ??
    wrapper.findComponent({ name: 'NonExistent' });
  const findLockCheckbox = () => findCheckboxByTestId('enforce-for-all-subgroups-checkbox');
  const findStorageLockCheckbox = () =>
    findCheckboxByTestId('enforce-storage-for-all-subgroups-checkbox');
  const findLockIcon = () => wrapper.findComponent(CascadingLockIcon);
  const findAuditEventStorageForm = () => wrapper.findComponent(DuoAuditEventStorageForm);
  const findSubSetting = (key) => wrapper.findComponentByTestId(`ai-governance-sub-setting-${key}`);
  const requestBody = () => JSON.parse(mockAxios.history.patch[0].data);

  beforeEach(() => {
    mockAxios = new MockAdapter(axios);
    mockAxios.onPatch(updatePath).reply(HTTP_STATUS_OK, {});
  });

  afterEach(() => {
    mockAxios.restore();
  });

  describe('AI Governance toggle', () => {
    it('renders with the initial value and label', () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      expect(findToggle().props()).toMatchObject({
        value: true,
        label: 'Enable AI Governance',
        labelPosition: 'hidden',
      });
      expect(wrapper.findByTestId('ai-governance-label').text()).toBe('Enable AI Governance');
    });

    it('saves the new value and shows a success alert', async () => {
      createComponent();

      findToggle().vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({ group: { ai_governance_enabled: true } });
      expect(findToggle().props('value')).toBe(true);
      expect(createAlert).toHaveBeenCalledWith({
        message: 'AI Governance settings were successfully updated.',
        variant: 'success',
      });
    });

    it('reverts the value and shows the error when the save fails', async () => {
      mockAxios
        .onPatch(updatePath)
        .reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, { message: 'Setting is locked' });
      createComponent();

      findToggle().vm.$emit('change', true);
      await waitForPromises();

      expect(findToggle().props('value')).toBe(false);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Setting is locked', captureError: true }),
      );
    });
  });

  describe('lock checkbox', () => {
    it('renders with the initial value and the cascading settings strings', () => {
      createComponent({ props: { initialLockAiGovernanceEnabled: true } });

      expect(findLockCheckbox().props('checked')).toBe(true);
      expect(findLockCheckbox().text()).toContain('Enforce for all subgroups');
      expect(findLockCheckbox().text()).toContain('Subgroups cannot change this setting.');
    });

    it('saves the lock together with the current value', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findLockCheckbox().vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({
        group: { ai_governance_enabled: true, lock_ai_governance_enabled: true },
      });
    });
  });

  describe('when not locked', () => {
    beforeEach(() => {
      createComponent({
        props: {
          cascadingSettings: { lockedByAncestor: false, lockedByApplicationSetting: false },
        },
      });
    });

    it('enables the toggle', () => {
      expect(findToggle().props('disabled')).toBe(false);
    });

    it('does not render the lock icon', () => {
      expect(findLockIcon().exists()).toBe(false);
    });

    it('renders the lock checkbox', () => {
      expect(findLockCheckbox().exists()).toBe(true);
    });
  });

  describe.each`
    description                  | cascadingSettings
    ${'by an ancestor'}          | ${{ lockedByAncestor: true, lockedByApplicationSetting: false, ancestorNamespace: { fullName: 'Root', path: '/groups/root/-/edit' } }}
    ${'by the instance setting'} | ${{ lockedByAncestor: false, lockedByApplicationSetting: true }}
  `('when locked $description', ({ cascadingSettings }) => {
    beforeEach(() => {
      createComponent({ props: { cascadingSettings } });
    });

    it('disables the toggle', () => {
      expect(findToggle().props('disabled')).toBe(true);
    });

    it('renders the lock icon', () => {
      expect(findLockIcon().props()).toEqual({
        isLockedByGroupAncestor: cascadingSettings.lockedByAncestor,
        isLockedByApplicationSettings: cascadingSettings.lockedByApplicationSetting,
        ancestorNamespace: cascadingSettings.ancestorNamespace ?? null,
        iconSize: 16,
      });
    });

    it('does not render the lock checkbox', () => {
      expect(findLockCheckbox().exists()).toBe(false);
    });
  });

  describe('AI audit event storage', () => {
    it('passes the AI Governance tooltip', () => {
      createComponent();

      expect(findAuditEventStorageForm().props('disabledTooltip')).toBe(
        'Turn on AI Governance to change this setting.',
      );
    });

    it.each`
      initialAiGovernanceEnabled | disabledCheckbox
      ${false}                   | ${true}
      ${true}                    | ${false}
    `(
      'sets disabledCheckbox to $disabledCheckbox when AI Governance is $initialAiGovernanceEnabled',
      ({ initialAiGovernanceEnabled, disabledCheckbox }) => {
        createComponent({ props: { initialAiGovernanceEnabled } });

        expect(findAuditEventStorageForm().props('disabledCheckbox')).toBe(disabledCheckbox);
      },
    );

    it('enables the storage setting after AI Governance is turned on', async () => {
      createComponent();

      findToggle().vm.$emit('change', true);
      await waitForPromises();

      expect(findAuditEventStorageForm().props('disabledCheckbox')).toBe(false);
    });

    it('disables the governance toggle while saving the storage setting', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findAuditEventStorageForm().vm.$emit('change', true);
      await nextTick();

      expect(findToggle().props('disabled')).toBe(true);
      expect(findAuditEventStorageForm().props('disabledCheckbox')).toBe(true);
      expect(findAuditEventStorageForm().props('disabledTooltip')).toBe('');

      await waitForPromises();

      expect(findToggle().props('disabled')).toBe(false);
      expect(findAuditEventStorageForm().props('disabledCheckbox')).toBe(false);
    });

    it('saves the storage setting when it changes', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findAuditEventStorageForm().vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({ group: { ai_audit_events_storage_enabled: true } });
      expect(findAuditEventStorageForm().props('checked')).toBe(true);
    });

    it('reverts the storage setting and shows the error when the save fails', async () => {
      mockAxios
        .onPatch(updatePath)
        .reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, { message: 'Setting is locked' });
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findAuditEventStorageForm().vm.$emit('change', true);
      await waitForPromises();

      expect(findAuditEventStorageForm().props('checked')).toBe(false);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Setting is locked', captureError: true }),
      );
    });
  });

  describe('AI audit event storage lock checkbox', () => {
    it('renders with the initial value and the cascading settings strings', () => {
      createComponent({ props: { initialLockAiAuditEventsStorageEnabled: true } });

      expect(findStorageLockCheckbox().props('checked')).toBe(true);
      expect(findStorageLockCheckbox().text()).toContain('Enforce for all subgroups');
      expect(findStorageLockCheckbox().text()).toContain('Subgroups cannot change this setting.');
    });

    it('saves the lock together with the current storage value', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findStorageLockCheckbox().vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({
        group: {
          ai_audit_events_storage_enabled: false,
          lock_ai_audit_events_storage_enabled: true,
        },
      });
      expect(findStorageLockCheckbox().props('checked')).toBe(true);
    });

    it('is independent of the AI Governance lock', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findStorageLockCheckbox().vm.$emit('change', true);
      await waitForPromises();

      expect(findLockCheckbox().props('checked')).toBe(false);
    });

    it('reverts the lock and shows the error when the save fails', async () => {
      mockAxios
        .onPatch(updatePath)
        .reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, { message: 'Setting is locked' });
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findStorageLockCheckbox().vm.$emit('change', true);
      await waitForPromises();

      expect(findStorageLockCheckbox().props('checked')).toBe(false);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Setting is locked', captureError: true }),
      );
    });

    it.each`
      initialAiGovernanceEnabled | disabled
      ${false}                   | ${true}
      ${true}                    | ${false}
    `(
      'sets disabled to $disabled when AI Governance is $initialAiGovernanceEnabled',
      ({ initialAiGovernanceEnabled, disabled }) => {
        createComponent({ props: { initialAiGovernanceEnabled } });

        expect(findStorageLockCheckbox().props('disabled')).toBe(disabled);
      },
    );

    it('is disabled while saving', async () => {
      createComponent({ props: { initialAiGovernanceEnabled: true } });

      findStorageLockCheckbox().vm.$emit('change', true);
      await nextTick();

      expect(findStorageLockCheckbox().props('disabled')).toBe(true);

      await waitForPromises();

      expect(findStorageLockCheckbox().props('disabled')).toBe(false);
    });

    describe.each`
      description                  | storageCascadingSettings
      ${'by an ancestor'}          | ${{ lockedByAncestor: true, lockedByApplicationSetting: false }}
      ${'by the instance setting'} | ${{ lockedByAncestor: false, lockedByApplicationSetting: true }}
    `('when storage is locked $description', ({ storageCascadingSettings }) => {
      it('does not render the checkbox', () => {
        createComponent({ storageCascadingSettings });

        expect(findStorageLockCheckbox().exists()).toBe(false);
      });
    });

    it('is not hidden when only AI Governance is locked', () => {
      createComponent({ props: { cascadingSettings: { lockedByAncestor: true } } });

      expect(findStorageLockCheckbox().exists()).toBe(true);
    });
  });

  describe('AI Governance sub-settings', () => {
    const subSettings = [
      {
        key: 'dapDashboard',
        param: 'ai_governance_dap_dashboard_enabled',
        label: 'Enable GitLab Duo Agent Platform dashboard',
      },
      {
        key: 'externalAgentsDashboard',
        param: 'ai_governance_external_agents_dashboard_enabled',
        label: 'Enable external agents dashboard',
      },
      {
        key: 'mcpAuditing',
        param: 'ai_governance_mcp_auditing_enabled',
        label: 'Enable MCP auditing',
      },
    ];

    it('renders the sub-settings in order', () => {
      createComponent();

      expect(
        wrapper.findAllComponents(AiGovernanceSubSetting).wrappers.map((w) => w.props('label')),
      ).toEqual(subSettings.map(({ label }) => label));
    });

    it('renders the descriptions', () => {
      createComponent();

      expect(findSubSetting('dapDashboard').props('helpText')).toBe(
        'For DAP agents: govern the GitLab Duo Agent Platform agents and flows.',
      );
      expect(findSubSetting('externalAgentsDashboard').props('helpText')).toBe(
        'For externally connected agents (ECAs): govern agents that connect to GitLab from outside, such as Claude Code and Codex, through the GitLab MCP server or GLab.',
      );
    });

    describe.each(subSettings)('$label', ({ key, param }) => {
      const cascadingSettings = { lockedByAncestor: true, lockedByApplicationSetting: false };

      it('renders the initial values and cascading settings', () => {
        createComponent({
          props: {
            initialSubSettings: { [key]: { enabled: true, locked: true, cascadingSettings } },
          },
        });

        expect(findSubSetting(key).props()).toMatchObject({
          value: true,
          lockValue: true,
          cascadingSettings,
          canLock: true,
          lockLabel: 'Enforce for all subgroups',
          lockHelpText: 'Subgroups cannot change this setting.',
        });
      });

      it('defaults to off without initial values', () => {
        createComponent();

        expect(findSubSetting(key).props()).toMatchObject({
          value: false,
          lockValue: false,
          cascadingSettings: {},
        });
      });

      it.each`
        initialAiGovernanceEnabled | canUpdateAiAuditEventsStorage | disabled | disabledTooltip
        ${false}                   | ${true}                       | ${true}  | ${'Turn on AI Governance to change this setting.'}
        ${true}                    | ${false}                      | ${true}  | ${"You don't have permission to change this setting."}
        ${true}                    | ${true}                       | ${false} | ${'Turn on AI Governance to change this setting.'}
      `(
        'sets disabled to $disabled when AI Governance is $initialAiGovernanceEnabled and permission is $canUpdateAiAuditEventsStorage',
        ({
          initialAiGovernanceEnabled,
          canUpdateAiAuditEventsStorage,
          disabled,
          disabledTooltip,
        }) => {
          createComponent({ props: { initialAiGovernanceEnabled, canUpdateAiAuditEventsStorage } });

          expect(findSubSetting(key).props('disabled')).toBe(disabled);
          expect(findSubSetting(key).props('disabledTooltip')).toBe(disabledTooltip);
        },
      );

      it('saves the new value', async () => {
        createComponent({ props: { initialAiGovernanceEnabled: true } });

        findSubSetting(key).vm.$emit('change', true);
        await waitForPromises();

        expect(requestBody()).toEqual({ group: { [param]: true } });
        expect(findSubSetting(key).props('value')).toBe(true);
      });

      it('is disabled while saving', async () => {
        createComponent({ props: { initialAiGovernanceEnabled: true } });

        findSubSetting(key).vm.$emit('change', true);
        await nextTick();

        expect(findSubSetting(key).props('disabled')).toBe(true);
        expect(findSubSetting(key).props('disabledTooltip')).toBe('');

        await waitForPromises();

        expect(findSubSetting(key).props('disabled')).toBe(false);
      });

      it('reverts the value and shows the error when the save fails', async () => {
        mockAxios
          .onPatch(updatePath)
          .reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, { message: 'Setting is locked' });
        createComponent({ props: { initialAiGovernanceEnabled: true } });

        findSubSetting(key).vm.$emit('change', true);
        await waitForPromises();

        expect(findSubSetting(key).props('value')).toBe(false);
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({ message: 'Setting is locked', captureError: true }),
        );
      });

      it('saves the lock together with the current value', async () => {
        createComponent({
          props: {
            initialAiGovernanceEnabled: true,
            initialSubSettings: { [key]: { enabled: true } },
          },
        });

        findSubSetting(key).vm.$emit('lock-change', true);
        await waitForPromises();

        expect(requestBody()).toEqual({ group: { [param]: true, [`lock_${param}`]: true } });
        expect(findSubSetting(key).props('lockValue')).toBe(true);
      });

      it('reverts the lock when the save fails', async () => {
        mockAxios.onPatch(updatePath).reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, {});
        createComponent({ props: { initialAiGovernanceEnabled: true } });

        findSubSetting(key).vm.$emit('lock-change', true);
        await waitForPromises();

        expect(findSubSetting(key).props('lockValue')).toBe(false);
      });
    });
  });

  describe('AI audit event streaming', () => {
    const findStreaming = () =>
      wrapper.findComponentByTestId('ai-governance-audit-events-streaming');

    describe('without an initial streaming value', () => {
      beforeEach(() => {
        createComponent({ props: { initialAiGovernanceEnabled: true } });
      });

      it('does not render the setting', () => {
        expect(findStreaming().exists()).toBe(false);
      });
    });

    describe('with an initial streaming value', () => {
      beforeEach(() => {
        createComponent({
          props: { initialAiGovernanceEnabled: true, initialAiAuditEventsStreamingEnabled: true },
        });
      });

      it('renders the setting inside the sub-settings without a lock', () => {
        expect(
          wrapper
            .findByTestId('ai-governance-sub-settings')
            .find('[data-testid="ai-governance-audit-events-streaming"]')
            .exists(),
        ).toBe(true);
        expect(findStreaming().props()).toMatchObject({
          label: 'Enable AI audit event streaming',
          helpText:
            'Stream AI audit events to configured external audit event streaming destinations. Requires AI Governance. For externally connected agents, also requires the external agents dashboard.',
          value: true,
          disabled: false,
          canLock: false,
        });
      });

      it('saves the new value', async () => {
        findStreaming().vm.$emit('change', false);
        await waitForPromises();

        expect(requestBody()).toEqual({ group: { ai_audit_events_streaming_enabled: false } });
        expect(findStreaming().props('value')).toBe(false);
      });

      it('is disabled while saving', async () => {
        findStreaming().vm.$emit('change', false);
        await nextTick();

        expect(findStreaming().props('disabled')).toBe(true);

        await waitForPromises();

        expect(findStreaming().props('disabled')).toBe(false);
      });
    });

    describe('when AI Governance is off and streaming is off', () => {
      beforeEach(() => {
        createComponent({ props: { initialAiAuditEventsStreamingEnabled: false } });
      });

      it('disables the setting with the AI Governance tooltip', () => {
        expect(findStreaming().props()).toMatchObject({
          disabled: true,
          disabledTooltip: 'Turn on AI Governance to change this setting.',
        });
      });
    });

    describe('when AI Governance is off and streaming is on', () => {
      beforeEach(() => {
        createComponent({ props: { initialAiAuditEventsStreamingEnabled: true } });
      });

      it('enables the setting', () => {
        expect(findStreaming().props('disabled')).toBe(false);
      });

      it('saves turning streaming off, then disables the setting', async () => {
        findStreaming().vm.$emit('change', false);
        await waitForPromises();

        expect(requestBody()).toEqual({ group: { ai_audit_events_streaming_enabled: false } });
        expect(findStreaming().props()).toMatchObject({ value: false, disabled: true });
      });
    });

    describe('when the save fails', () => {
      beforeEach(async () => {
        mockAxios
          .onPatch(updatePath)
          .reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, { message: 'Something went wrong' });
        createComponent({
          props: { initialAiGovernanceEnabled: true, initialAiAuditEventsStreamingEnabled: false },
        });

        findStreaming().vm.$emit('change', true);
        await waitForPromises();
      });

      it('reverts the value and shows the error', () => {
        expect(findStreaming().props('value')).toBe(false);
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({ message: 'Something went wrong', captureError: true }),
        );
      });
    });
  });

  describe('project mode', () => {
    const projectUpdatePath = '/group/project/-/settings/secure/ai_governance';

    beforeEach(() => {
      mockAxios.onPatch(projectUpdatePath).reply(HTTP_STATUS_OK, {});
    });

    it('sends the changes under the given param key', async () => {
      createComponent({
        props: { paramKey: 'project', canLock: false, updatePath: projectUpdatePath },
      });

      findToggle().vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({ project: { ai_governance_enabled: true } });
    });

    it('does not render either lock checkbox', () => {
      createComponent({ props: { paramKey: 'project', canLock: false } });

      expect(findLockCheckbox().exists()).toBe(false);
      expect(findStorageLockCheckbox().exists()).toBe(false);
    });

    it('does not allow locking the sub-settings', () => {
      createComponent({ props: { paramKey: 'project', canLock: false } });

      expect(findSubSetting('mcpAuditing').props('canLock')).toBe(false);
    });

    it('sends sub-setting changes under the given param key', async () => {
      createComponent({
        props: {
          initialAiGovernanceEnabled: true,
          paramKey: 'project',
          canLock: false,
          updatePath: projectUpdatePath,
        },
      });

      findSubSetting('mcpAuditing').vm.$emit('change', true);
      await waitForPromises();

      expect(requestBody()).toEqual({ project: { ai_governance_mcp_auditing_enabled: true } });
    });

    it('disables the storage setting without permission to update it', () => {
      createComponent({
        props: {
          initialAiGovernanceEnabled: true,
          canUpdateAiAuditEventsStorage: false,
        },
      });

      expect(findAuditEventStorageForm().props('disabledCheckbox')).toBe(true);
      expect(findAuditEventStorageForm().props('disabledTooltip')).toBe(
        "You don't have permission to change this setting.",
      );
    });
  });

  describe('instance mode', () => {
    const adminUpdatePath = '/admin/application_settings/security_and_compliance';
    const lockLabel = 'Enforce for all groups';
    const lockHelpText = 'Groups cannot change this setting.';

    beforeEach(() => {
      mockAxios.onPatch(adminUpdatePath).reply(HTTP_STATUS_OK);
      createComponent({
        props: {
          initialAiGovernanceEnabled: true,
          paramKey: 'application_setting',
          updatePath: adminUpdatePath,
          lockLabel,
          lockHelpText,
        },
      });
    });

    it.each`
      description             | findCheckbox
      ${'AI Governance lock'} | ${findLockCheckbox}
      ${'storage lock'}       | ${findStorageLockCheckbox}
    `('renders the given text on the $description checkbox', ({ findCheckbox }) => {
      expect(findCheckbox().text()).toContain(lockLabel);
      expect(findCheckbox().text()).toContain(lockHelpText);
      expect(findCheckbox().text()).not.toContain('subgroups');
    });

    it('passes the given lock text to the sub-settings', () => {
      expect(findSubSetting('dapDashboard').props()).toMatchObject({ lockLabel, lockHelpText });
    });

    it('sends the lock under the given param key', async () => {
      findLockCheckbox().vm.$emit('change', true);
      await waitForPromises();

      expect(mockAxios.history.patch[0].url).toBe(adminUpdatePath);
      expect(requestBody()).toEqual({
        application_setting: { ai_governance_enabled: true, lock_ai_governance_enabled: true },
      });
    });
  });
});
