<script>
import {
  GlBadge,
  GlCard,
  GlFormGroup,
  GlFormRadio,
  GlFormRadioGroup,
  GlIcon,
  GlSprintf,
} from '@gitlab/ui';
import { formatNumber, n__ } from '~/locale';
import ScannersCard from './scanners_card.vue';

export default {
  name: 'EnableScannersSelectMode',
  components: {
    GlBadge,
    GlCard,
    GlFormGroup,
    GlFormRadio,
    GlFormRadioGroup,
    GlIcon,
    GlSprintf,
    ScannersCard,
  },
  inject: ['wizard'],
  props: {
    profilesCard: {
      type: Object,
      required: false,
      default: () => ScannersCard,
    },
  },
  computed: {
    attachMode: {
      get() {
        return this.wizard.attachMode;
      },
      set(value) {
        this.wizard.attachMode = value;
      },
    },
    projectCountsByMode() {
      return Object.fromEntries(
        this.wizard.attachModeOptions.map(({ value }) => {
          const counts = this.wizard.attachModeProjectCounts?.[value];
          return [
            value,
            (Array.isArray(counts) ? counts : [{ count: counts }]).filter(
              ({ count }) => count != null,
            ),
          ];
        }),
      );
    },
  },
  methods: {
    formatNumber,
    projectCountMessage({ label, count, isEstimate }) {
      if (!label) return n__('%{count} project', '%{count} projects', count);
      return isEstimate
        ? n__(
            'SecurityConfiguration|%{scanner} · Up to %{count} project',
            'SecurityConfiguration|%{scanner} · Up to %{count} projects',
            count,
          )
        : n__(
            'SecurityConfiguration|%{scanner} · %{count} project',
            'SecurityConfiguration|%{scanner} · %{count} projects',
            count,
          );
    },
  },
};
</script>
<template>
  <div>
    <component :is="profilesCard" editable />
    <gl-card class="gl-my-5">
      <template #header>
        <span class="gl-flex gl-items-center gl-gap-2">
          <gl-icon name="filter" />
          <strong>{{ s__('SecurityConfiguration|Mode') }}</strong>
        </span>
      </template>
      <gl-form-group
        :label="s__('SecurityConfiguration|Which projects get the scan profiles?')"
        label-sr-only
        class="gl-m-3"
      >
        <gl-form-radio-group v-model="attachMode" class="gl-flex gl-flex-col gl-gap-5">
          <gl-form-radio
            v-for="option in wizard.attachModeOptions"
            :key="option.value"
            :value="option.value"
          >
            <strong>{{ option.label }}</strong>
            <gl-badge v-if="option.recommended" variant="info">{{ __('Recommended') }}</gl-badge>
            <template #help>
              <span class="gl-flex gl-flex-col gl-items-start gl-gap-3">
                {{ option.help }}
                <span
                  v-if="projectCountsByMode[option.value].length"
                  class="gl-flex gl-flex-wrap gl-gap-2"
                >
                  <gl-badge
                    v-for="projectCount in projectCountsByMode[option.value]"
                    :key="projectCount.label"
                    variant="neutral"
                    data-testid="mode-project-count"
                  >
                    <span>
                      <gl-sprintf :message="projectCountMessage(projectCount)">
                        <template #scanner>{{ projectCount.label }}</template>
                        <template #count>
                          <strong>{{ formatNumber(projectCount.count) }}</strong>
                        </template>
                      </gl-sprintf>
                    </span>
                  </gl-badge>
                </span>
              </span>
            </template>
          </gl-form-radio>
        </gl-form-radio-group>
      </gl-form-group>
    </gl-card>
  </div>
</template>
