<script>
import { GlFormCheckbox, GlToggle, GlTooltipDirective } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';

export default {
  name: 'AiGovernanceSubSetting',
  components: {
    GlFormCheckbox,
    GlToggle,
    CascadingLockIcon,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    label: {
      type: String,
      required: true,
    },
    helpText: {
      type: String,
      required: true,
    },
    value: {
      type: Boolean,
      required: true,
    },
    lockValue: {
      type: Boolean,
      required: false,
      default: false,
    },
    cascadingSettings: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    disabledTooltip: {
      type: String,
      required: false,
      default: '',
    },
    canLock: {
      type: Boolean,
      required: false,
      default: true,
    },
    lockLabel: {
      type: String,
      required: true,
    },
    lockHelpText: {
      type: String,
      required: true,
    },
  },
  emits: ['change', 'lock-change'],
  data() {
    return {
      helpTextId: uniqueId('ai-governance-sub-setting-help-'),
    };
  },
  computed: {
    isLocked() {
      return Boolean(
        this.cascadingSettings.lockedByAncestor ||
        this.cascadingSettings.lockedByApplicationSetting,
      );
    },
  },
};
</script>
<template>
  <div>
    <!-- The grid centers the toggle on the label row only. GlToggle only renders help text with
    its label on top, so the hidden label and aria-describedby keep it accessible. -->
    <!-- eslint-disable-next-line tailwindcss/no-arbitrary-value -->
    <div class="gl-grid gl-grid-cols-[auto_1fr] gl-items-center gl-gap-x-3">
      <gl-toggle
        :value="value"
        :disabled="disabled || isLocked"
        :label="label"
        label-position="hidden"
        :aria-describedby="helpTextId"
        data-testid="sub-setting-toggle"
        @change="$emit('change', $event)"
      />

      <div class="gl-flex gl-items-center gl-gap-2">
        <span
          v-gl-tooltip="disabled ? disabledTooltip : ''"
          class="gl-font-bold"
          aria-hidden="true"
          data-testid="sub-setting-label"
          >{{ label }}</span
        >
        <cascading-lock-icon
          v-if="isLocked"
          :is-locked-by-group-ancestor="Boolean(cascadingSettings.lockedByAncestor)"
          :is-locked-by-application-settings="Boolean(cascadingSettings.lockedByApplicationSetting)"
          :ancestor-namespace="cascadingSettings.ancestorNamespace"
        />
      </div>

      <div class="gl-col-start-2">
        <span :id="helpTextId" class="gl-block gl-text-subtle" data-testid="sub-setting-help-text">
          {{ helpText }}
        </span>

        <gl-form-checkbox
          v-if="canLock && !isLocked"
          :checked="lockValue"
          :disabled="disabled"
          class="gl-mb-0 gl-mt-3"
          data-testid="sub-setting-lock-checkbox"
          @change="$emit('lock-change', $event)"
        >
          {{ lockLabel }}
          <template #help>
            {{ lockHelpText }}
          </template>
        </gl-form-checkbox>
      </div>
    </div>
  </div>
</template>
