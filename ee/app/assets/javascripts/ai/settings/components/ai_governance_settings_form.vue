<script>
import { GlFormCheckbox, GlToggle } from '@gitlab/ui';
import axios from '~/lib/utils/axios_utils';
import { createAlert, VARIANT_SUCCESS } from '~/alert';
import { s__ } from '~/locale';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import DuoAuditEventStorageForm from './duo_audit_event_storage_form.vue';
import AiGovernanceSubSetting from './ai_governance_sub_setting.vue';

const SUB_SETTINGS = [
  {
    key: 'dapDashboard',
    param: 'ai_governance_dap_dashboard_enabled',
    label: s__('AiGovernance|Enable GitLab Duo Agent Platform dashboard'),
    helpText: s__(
      'AiGovernance|For DAP agents: govern the GitLab Duo Agent Platform agents and flows.',
    ),
  },
  {
    key: 'externalAgentsDashboard',
    param: 'ai_governance_external_agents_dashboard_enabled',
    label: s__('AiGovernance|Enable external agents dashboard'),
    helpText: s__(
      'AiGovernance|For externally connected agents (ECAs): govern agents that connect to GitLab from outside, such as Claude Code and Codex, through the GitLab MCP server or GLab.',
    ),
  },
  {
    key: 'mcpAuditing',
    param: 'ai_governance_mcp_auditing_enabled',
    label: s__('AiGovernance|Enable MCP auditing'),
    helpText: s__('AiGovernance|Store audit events from MCP tool calls.'),
  },
];

export default {
  name: 'AiGovernanceSettingsForm',
  components: {
    GlFormCheckbox,
    GlToggle,
    CascadingLockIcon,
    DuoAuditEventStorageForm,
    AiGovernanceSubSetting,
  },
  inject: ['aiAuditEventsStorageEnabled', 'aiAuditEventsStorageCascadingSettings'],
  SUB_SETTINGS,
  props: {
    initialAiGovernanceEnabled: {
      type: Boolean,
      required: true,
    },
    initialLockAiGovernanceEnabled: {
      type: Boolean,
      required: true,
    },
    initialLockAiAuditEventsStorageEnabled: {
      type: Boolean,
      required: true,
    },
    cascadingSettings: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    // Keyed by SUB_SETTINGS key, each `{ enabled, locked, cascadingSettings }`.
    initialSubSettings: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    updatePath: {
      type: String,
      required: true,
    },
    paramKey: {
      type: String,
      required: false,
      default: 'group',
    },
    canLock: {
      type: Boolean,
      required: false,
      default: true,
    },
    canUpdateAiAuditEventsStorage: {
      type: Boolean,
      required: false,
      default: true,
    },
    // Only the instance page passes this; null hides the streaming toggle.
    initialAiAuditEventsStreamingEnabled: {
      type: Boolean,
      required: false,
      default: null,
    },
    lockLabel: {
      type: String,
      required: false,
      default: () => s__('CascadingSettings|Enforce for all subgroups'),
    },
    lockHelpText: {
      type: String,
      required: false,
      default: () => s__('CascadingSettings|Subgroups cannot change this setting.'),
    },
  },
  data() {
    return {
      aiGovernanceEnabled: this.initialAiGovernanceEnabled,
      lockAiGovernanceEnabled: this.initialLockAiGovernanceEnabled,
      auditEventsStorageEnabled: this.aiAuditEventsStorageEnabled,
      lockAiAuditEventsStorageEnabled: this.initialLockAiAuditEventsStorageEnabled,
      subSettings: Object.fromEntries(
        SUB_SETTINGS.map(({ key }) => [
          key,
          {
            enabled: Boolean(this.initialSubSettings[key]?.enabled),
            locked: Boolean(this.initialSubSettings[key]?.locked),
          },
        ]),
      ),
      auditEventsStreamingEnabled: this.initialAiAuditEventsStreamingEnabled,
      isSaving: false,
    };
  },
  computed: {
    isStorageLocked() {
      return Boolean(
        this.aiAuditEventsStorageCascadingSettings?.lockedByAncestor ||
        this.aiAuditEventsStorageCascadingSettings?.lockedByApplicationSetting,
      );
    },
    storageDisabledTooltip() {
      if (this.isSaving) return '';
      if (!this.canUpdateAiAuditEventsStorage) {
        return s__("AiGovernance|You don't have permission to change this setting.");
      }

      return s__('AiGovernance|Turn on AI Governance to change this setting.');
    },
    showAuditEventsStreaming() {
      return this.initialAiAuditEventsStreamingEnabled !== null;
    },
    isLocked() {
      return Boolean(
        this.cascadingSettings.lockedByAncestor ||
        this.cascadingSettings.lockedByApplicationSetting,
      );
    },
  },
  methods: {
    async onToggleChange(value) {
      this.aiGovernanceEnabled = value;

      const saved = await this.save({ ai_governance_enabled: value });

      if (!saved) this.aiGovernanceEnabled = !value;
    },
    async onLockChange(value) {
      this.lockAiGovernanceEnabled = value;

      // The backend rejects locking an inherited (nil) value, so send the current value with the lock.
      const saved = await this.save({
        ai_governance_enabled: this.aiGovernanceEnabled,
        lock_ai_governance_enabled: value,
      });

      if (!saved) this.lockAiGovernanceEnabled = !value;
    },
    async onAuditEventsStorageChange(value) {
      this.auditEventsStorageEnabled = value;

      const saved = await this.save({ ai_audit_events_storage_enabled: value });

      if (!saved) this.auditEventsStorageEnabled = !value;
    },
    async onAuditEventsStorageLockChange(value) {
      this.lockAiAuditEventsStorageEnabled = value;

      // The backend rejects locking an inherited (nil) value, so send the current value with the lock.
      const saved = await this.save({
        ai_audit_events_storage_enabled: this.auditEventsStorageEnabled,
        lock_ai_audit_events_storage_enabled: value,
      });

      if (!saved) this.lockAiAuditEventsStorageEnabled = !value;
    },
    async onAuditEventsStreamingChange(value) {
      this.auditEventsStreamingEnabled = value;

      const saved = await this.save({ ai_audit_events_streaming_enabled: value });

      if (!saved) this.auditEventsStreamingEnabled = !value;
    },
    subSettingCascadingSettings(key) {
      return this.initialSubSettings[key]?.cascadingSettings || {};
    },
    async onSubSettingChange({ key, param }, value) {
      this.subSettings[key].enabled = value;

      const saved = await this.save({ [param]: value });

      if (!saved) this.subSettings[key].enabled = !value;
    },
    async onSubSettingLockChange({ key, param }, value) {
      this.subSettings[key].locked = value;

      // The backend rejects locking an inherited (nil) value, so send the current value with the lock.
      const saved = await this.save({
        [param]: this.subSettings[key].enabled,
        [`lock_${param}`]: value,
      });

      if (!saved) this.subSettings[key].locked = !value;
    },
    async save(attrs) {
      this.isSaving = true;

      try {
        await axios.patch(this.updatePath, { [this.paramKey]: attrs });

        createAlert({
          message: s__('AiGovernance|AI Governance settings were successfully updated.'),
          variant: VARIANT_SUCCESS,
        });

        return true;
      } catch (error) {
        createAlert({
          message:
            error.response?.data?.message ||
            s__('AiGovernance|Failed to update the AI Governance settings.'),
          captureError: true,
          error,
        });

        return false;
      } finally {
        this.isSaving = false;
      }
    },
  },
};
</script>
<template>
  <div>
    <!-- The grid centers the toggle on the label row only; the hidden label keeps it accessible. -->
    <!-- eslint-disable-next-line tailwindcss/no-arbitrary-value -->
    <div class="gl-grid gl-grid-cols-[auto_1fr] gl-items-center gl-gap-x-3">
      <gl-toggle
        :value="aiGovernanceEnabled"
        :disabled="isLocked || isSaving"
        :is-loading="isSaving"
        :label="s__('AiGovernance|Enable AI Governance')"
        label-position="hidden"
        data-testid="ai-governance-toggle"
        @change="onToggleChange"
      />

      <div class="gl-flex gl-items-center gl-gap-2">
        <span class="gl-font-bold" aria-hidden="true" data-testid="ai-governance-label">{{
          s__('AiGovernance|Enable AI Governance')
        }}</span>
        <cascading-lock-icon
          v-if="isLocked"
          data-testid="ai-governance-cascading-lock-icon"
          :is-locked-by-group-ancestor="Boolean(cascadingSettings.lockedByAncestor)"
          :is-locked-by-application-settings="Boolean(cascadingSettings.lockedByApplicationSetting)"
          :ancestor-namespace="cascadingSettings.ancestorNamespace"
        />
      </div>

      <gl-form-checkbox
        v-if="canLock && !isLocked"
        :checked="lockAiGovernanceEnabled"
        :disabled="isSaving"
        class="gl-col-start-2 gl-mb-0 gl-mt-3"
        data-testid="enforce-for-all-subgroups-checkbox"
        @change="onLockChange"
      >
        {{ lockLabel }}
        <template #help>
          {{ lockHelpText }}
        </template>
      </gl-form-checkbox>
    </div>

    <div
      class="gl-mt-5 gl-flex gl-flex-col gl-gap-5 gl-pl-7"
      data-testid="ai-governance-sub-settings"
    >
      <ai-governance-sub-setting
        v-for="subSetting in $options.SUB_SETTINGS"
        :key="subSetting.key"
        :data-testid="`ai-governance-sub-setting-${subSetting.key}`"
        :label="subSetting.label"
        :help-text="subSetting.helpText"
        :value="subSettings[subSetting.key].enabled"
        :lock-value="subSettings[subSetting.key].locked"
        :cascading-settings="subSettingCascadingSettings(subSetting.key)"
        :disabled="!aiGovernanceEnabled || !canUpdateAiAuditEventsStorage || isSaving"
        :disabled-tooltip="storageDisabledTooltip"
        :can-lock="canLock"
        :lock-label="lockLabel"
        :lock-help-text="lockHelpText"
        @change="onSubSettingChange(subSetting, $event)"
        @lock-change="onSubSettingLockChange(subSetting, $event)"
      />

      <!-- Streaming can be turned off without AI Governance, because turning AI Governance on
      cascades it to every unlocked group and project. -->
      <ai-governance-sub-setting
        v-if="showAuditEventsStreaming"
        data-testid="ai-governance-audit-events-streaming"
        :label="s__('AiGovernance|Enable AI audit event streaming')"
        :help-text="
          s__(
            'AiGovernance|Stream AI audit events to configured external audit event streaming destinations. Requires AI Governance. For externally connected agents, also requires the external agents dashboard.',
          )
        "
        :value="auditEventsStreamingEnabled"
        :disabled="isSaving || (!aiGovernanceEnabled && !auditEventsStreamingEnabled)"
        :disabled-tooltip="storageDisabledTooltip"
        :can-lock="false"
        :lock-label="lockLabel"
        :lock-help-text="lockHelpText"
        @change="onAuditEventsStreamingChange"
      />
    </div>

    <duo-audit-event-storage-form
      class="gl-mt-5"
      :checked="auditEventsStorageEnabled"
      :disabled-checkbox="!aiGovernanceEnabled || !canUpdateAiAuditEventsStorage || isSaving"
      :disabled-tooltip="storageDisabledTooltip"
      @change="onAuditEventsStorageChange"
    />

    <gl-form-checkbox
      v-if="canLock && !isStorageLocked"
      :checked="lockAiAuditEventsStorageEnabled"
      :disabled="!aiGovernanceEnabled || isSaving"
      data-testid="enforce-storage-for-all-subgroups-checkbox"
      @change="onAuditEventsStorageLockChange"
    >
      {{ lockLabel }}
      <template #help>
        {{ lockHelpText }}
      </template>
    </gl-form-checkbox>
  </div>
</template>
