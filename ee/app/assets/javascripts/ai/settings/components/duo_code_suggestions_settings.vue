<script>
import { GlFormCheckbox, GlFormGroup, GlToggle, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import DuoReadinessSection from '~/ai/settings/readiness/components/duo_readiness_section.vue';
import { isLocked, lockIconProps } from '../readiness/group_readiness';

export default {
  name: 'DuoCodeSuggestionsSettings',
  i18n: {
    title: s__('AiPowered|Code Suggestions'),
    label: s__('AiPowered|Allow Code Suggestions'),
    duoUnavailable: s__('AiPowered|This setting only applies when GitLab Duo is available.'),
  },
  components: {
    CascadingLockIcon,
    DuoReadinessRow,
    DuoReadinessSection,
    GlFormCheckbox,
    GlFormGroup,
    GlToggle,
  },
  directives: {
    tooltip: GlTooltipDirective,
  },
  inject: {
    isGroupSettings: {},
    isSaaS: { default: false },
    duoCodeSuggestionsCascadingSettings: {},
  },
  props: {
    duoCodeSuggestionsAvailability: {
      type: Boolean,
      required: true,
    },
    disabledCheckbox: {
      type: Boolean,
      required: true,
    },
    sectioned: {
      type: Boolean,
      required: false,
      default: false,
    },
    headingTag: {
      type: String,
      required: false,
      default: 'h2',
      validator: (value) => ['h2', 'h3', 'h4'].includes(value),
    },
  },
  emits: ['change'],
  computed: {
    enabled: {
      get() {
        return this.duoCodeSuggestionsAvailability;
      },
      set(value) {
        this.$emit('change', value);
      },
    },
    locked() {
      return isLocked(this.duoCodeSuggestionsCascadingSettings);
    },
    disabled() {
      return this.disabledCheckbox || this.locked;
    },
    rowDescription() {
      return this.disabledCheckbox ? this.$options.i18n.duoUnavailable : this.helpText;
    },
    helpText() {
      if (!this.isGroupSettings) {
        return s__(
          'AiPowered|Allow code completion and code generation in the IDE for the instance. When turned off, groups and projects cannot turn it on.',
        );
      }

      return this.isSaaS
        ? s__(
            'AiPowered|Allow code completion and code generation in the IDE for this group and its subgroups and projects. When turned off, subgroups and projects cannot turn it on.',
          )
        : s__(
            'AiPowered|Allow code completion and code generation in the IDE for this group and its subgroups and projects. When turned off, subgroups and projects cannot turn it on. Only IDE extensions that check this setting apply it. To block all requests, an administrator must turn off the setting for the instance.',
          );
    },
  },
  methods: {
    lockIconProps,
  },
};
</script>

<template>
  <duo-readiness-section
    v-if="sectioned"
    :title="$options.i18n.title"
    :heading-tag="headingTag"
    data-testid="duo-code-suggestions-settings"
  >
    <duo-readiness-row
      :title="$options.i18n.label"
      :description="rowDescription"
      :disabled="disabledCheckbox"
      data-testid="duo-code-suggestions-row"
    >
      <template v-if="locked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(duoCodeSuggestionsCascadingSettings)"
          class="gl-ml-1"
        />
      </template>
      <gl-toggle
        :value="duoCodeSuggestionsAvailability"
        :disabled="disabled"
        :label="$options.i18n.label"
        label-position="hidden"
        data-testid="duo-code-suggestions-toggle"
        @change="$emit('change', $event)"
      />
    </duo-readiness-row>
  </duo-readiness-section>
  <gl-form-group v-else :label="$options.i18n.title" data-testid="duo-code-suggestions-settings">
    <gl-form-checkbox
      v-model="enabled"
      data-testid="duo-code-suggestions-checkbox"
      :disabled="disabled"
    >
      <div class="gl-flex">
        <span v-tooltip:[disabledCheckbox]="$options.i18n.duoUnavailable">{{
          $options.i18n.label
        }}</span>
        <cascading-lock-icon
          v-if="locked"
          v-bind="lockIconProps(duoCodeSuggestionsCascadingSettings)"
          class="gl-flex gl-h-0 gl-items-center gl-self-center"
        />
      </div>
      <template #help>{{ helpText }}</template>
    </gl-form-checkbox>
  </gl-form-group>
</template>
