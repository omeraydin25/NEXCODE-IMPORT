<script>
import { GlFormGroup, GlFormInput, GlFormRadioGroup } from '@gitlab/ui';
import {
  TRIAGE_DEPENDENCY_LIMITS,
  TRIAGE_UPGRADE_POLICIES,
} from 'ee/security_configuration/constants';
import StringListTokenSelector from './string_list_token_selector.vue';

export default {
  name: 'TriageDependencySettings',
  components: {
    GlFormGroup,
    GlFormInput,
    GlFormRadioGroup,
    StringListTokenSelector,
  },
  props: {
    settings: {
      type: Object,
      required: true,
    },
    errors: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  computed: {
    upgradePolicyOptions() {
      return Object.entries(TRIAGE_UPGRADE_POLICIES).map(([value, text]) => ({ value, text }));
    },
  },
  methods: {
    stateFor(key) {
      return this.errors[key] ? false : null;
    },
    changeNumber(key, value) {
      this.$emit('change', { key, value: value === '' ? '' : Number(value) });
    },
  },
  RUNNER_TAGS_PLACEHOLDER: 'saas-linux-large-amd64',
  TRIAGE_DEPENDENCY_LIMITS,
};
</script>

<template>
  <div data-testid="dependency-settings">
    <gl-form-group
      :label="s__('ScanProfiles|Upgrade policy')"
      :description="s__('ScanProfiles|The highest version bump allowed when remediating.')"
    >
      <gl-form-radio-group
        :checked="settings.upgradePolicy"
        :options="upgradePolicyOptions"
        :disabled="disabled"
        stacked
        data-testid="upgrade-policy-radios"
        @change="$emit('change', { key: 'upgradePolicy', value: $event })"
      />
    </gl-form-group>

    <gl-form-group
      :label="s__('ScanProfiles|Cooldown')"
      label-for="triage-dependency-cooldown"
      :description="
        s__(
          'ScanProfiles|Minimum number of days after a package is released before it can be used. 0 means no cooldown.',
        )
      "
      :state="stateFor('cooldown')"
      :invalid-feedback="errors.cooldown"
    >
      <gl-form-input
        id="triage-dependency-cooldown"
        :value="settings.cooldown"
        type="number"
        :min="$options.TRIAGE_DEPENDENCY_LIMITS.cooldown.min"
        :max="$options.TRIAGE_DEPENDENCY_LIMITS.cooldown.max"
        :state="stateFor('cooldown')"
        :disabled="disabled"
        class="gl-w-1/3"
        data-testid="cooldown-input"
        @input="changeNumber('cooldown', $event)"
      />
    </gl-form-group>

    <gl-form-group
      :label="s__('ScanProfiles|Open merge requests')"
      label-for="triage-dependency-open-merge-requests"
      :description="s__('ScanProfiles|How many merge requests this may have open at once.')"
      :state="stateFor('openMergeRequestsLimit')"
      :invalid-feedback="errors.openMergeRequestsLimit"
    >
      <gl-form-input
        id="triage-dependency-open-merge-requests"
        :value="settings.openMergeRequestsLimit"
        type="number"
        :min="$options.TRIAGE_DEPENDENCY_LIMITS.openMergeRequestsLimit.min"
        :max="$options.TRIAGE_DEPENDENCY_LIMITS.openMergeRequestsLimit.max"
        :state="stateFor('openMergeRequestsLimit')"
        :disabled="disabled"
        class="gl-w-1/3"
        data-testid="open-merge-requests-input"
        @input="changeNumber('openMergeRequestsLimit', $event)"
      />
    </gl-form-group>

    <gl-form-group
      :label="s__('ScanProfiles|Runner tags')"
      :description="
        s__(
          'ScanProfiles|Tags of the runners that run the auto-remediation job. Leave empty to use any runner.',
        )
      "
      :state="stateFor('runnerTags')"
      :invalid-feedback="errors.runnerTags"
    >
      <string-list-token-selector
        :value="settings.runnerTags"
        :aria-label="s__('ScanProfiles|Runner tags')"
        :placeholder="$options.RUNNER_TAGS_PLACEHOLDER"
        :disabled="disabled"
        data-testid="runner-tags-input"
        @input="$emit('change', { key: 'runnerTags', value: $event })"
      />
    </gl-form-group>
  </div>
</template>
