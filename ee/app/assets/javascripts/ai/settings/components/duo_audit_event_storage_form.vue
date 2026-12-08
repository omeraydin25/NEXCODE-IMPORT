<script>
import { GlFormCheckbox, GlFormGroup, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';

export default {
  name: 'DuoAuditEventStorageForm',
  components: {
    GlFormCheckbox,
    GlFormGroup,
    CascadingLockIcon,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: ['aiAuditEventsStorageEnabled', 'aiAuditEventsStorageCascadingSettings'],
  props: {
    disabledCheckbox: {
      type: Boolean,
      required: false,
      default: false,
    },
    disabledTooltip: {
      type: String,
      required: false,
      default: () => s__('AiPowered|This setting only applies when GitLab Duo is available.'),
    },
    checked: {
      type: Boolean,
      required: false,
      default: null,
    },
  },
  emits: ['change'],
  data() {
    return {
      auditEventsStorageEnabled: this.aiAuditEventsStorageEnabled,
    };
  },
  computed: {
    cascadingSettingsData() {
      return this.aiAuditEventsStorageCascadingSettings || {};
    },
    showCascadingIcon() {
      return Boolean(Object.keys(this.cascadingSettingsData).length);
    },
    isLocked() {
      return Boolean(
        this.cascadingSettingsData.lockedByAncestor ||
        this.cascadingSettingsData.lockedByApplicationSetting,
      );
    },
  },
  watch: {
    checked(value) {
      if (value !== null) this.auditEventsStorageEnabled = value;
    },
  },
  methods: {
    checkboxChanged() {
      this.$emit('change', this.auditEventsStorageEnabled);
    },
  },
};
</script>
<template>
  <div>
    <gl-form-group :label="s__('AiPowered|AI audit event storage')">
      <div class="gl-flex gl-items-center gl-gap-2">
        <gl-form-checkbox
          v-model="auditEventsStorageEnabled"
          data-testid="ai-audit-events-storage-checkbox"
          :disabled="disabledCheckbox || isLocked"
          @change="checkboxChanged"
        >
          <span
            id="ai-audit-events-storage-checkbox-label"
            v-gl-tooltip="disabledCheckbox ? disabledTooltip : ''"
            data-testid="ai-audit-events-storage-label"
            >{{ s__('AiPowered|Store AI audit events') }}</span
          >
          <template #help>
            {{
              s__(
                'AiPowered|When you turn on this setting, GitLab stores new AI audit events to the database or ClickHouse and to the audit log file (audit_json.log). Real-time streaming of AI audit events is not affected.',
              )
            }}
          </template>
        </gl-form-checkbox>
        <cascading-lock-icon
          v-if="showCascadingIcon"
          data-testid="ai-audit-events-storage-cascading-lock-icon"
          :is-locked-by-group-ancestor="cascadingSettingsData.lockedByAncestor"
          :is-locked-by-application-settings="cascadingSettingsData.lockedByApplicationSetting"
          :ancestor-namespace="cascadingSettingsData.ancestorNamespace"
        />
      </div>
    </gl-form-group>
  </div>
</template>
