<script>
import { GlSprintf, GlFormCheckbox, GlPopover } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import PromoPageLink from '~/vue_shared/components/promo_page_link/promo_page_link.vue';

export default {
  name: 'DuoExperimentBetaFeaturesForm',
  components: {
    GlSprintf,
    GlFormCheckbox,
    GlPopover,
    PromoPageLink,
  },
  inject: ['areExperimentSettingsAllowed'],
  props: {
    // Renders the heading at the level the redesigned group settings use.
    sectioned: {
      type: Boolean,
      required: false,
      default: false,
    },
    sectionedHeadingTag: {
      type: String,
      required: false,
      default: 'h3',
    },
    disabledCheckbox: {
      type: Boolean,
      required: true,
    },
    experimentFeaturesEnabled: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['change'],
  data() {
    return {
      experimentsEnabled: this.experimentFeaturesEnabled,
    };
  },
  methods: {
    checkboxChanged() {
      this.$emit('change', this.experimentsEnabled);
    },
  },
  experimentBetaHelpPath: helpPagePath('policy/development_stages_support'),
  // eslint-disable-next-line @gitlab/no-hardcoded-urls -- External GitLab handbook URL used with PromoPageLink, which prepends the about.gitlab.com base URL
  testingAgreementPath: `/handbook/legal/testing-agreement/`,
};
</script>
<template>
  <div v-if="areExperimentSettingsAllowed">
    <component
      :is="sectioned ? sectionedHeadingTag : 'h2'"
      :class="sectioned ? 'gl-heading-5 gl-mb-2 gl-mt-6' : 'gl-heading-3 gl-mb-2 gl-mt-6'"
      data-testid="features-subsection-header"
    >
      {{
        sectioned ? s__('DuoAgentPlatform|Experimental and beta features') : __('Feature preview')
      }}
    </component>
    <p class="gl-text-subtle" data-testid="features-subsection-description">
      {{ s__('AiPowered|Access AI features prior to general availability.') }}
    </p>
    <gl-form-checkbox
      v-model="experimentsEnabled"
      data-testid="use-experimental-features-checkbox"
      :disabled="disabledCheckbox"
      @change="checkboxChanged"
    >
      <span id="duo-experiment-checkbox-label">{{
        s__('AiPowered|Turn on experiment and beta GitLab Duo features')
      }}</span>
      <template #help>
        <gl-sprintf
          :message="
            s__(
              'AiPowered|By turning on these features, you accept the %{linkStart}GitLab Testing Agreement%{linkEnd}.',
            )
          "
        >
          <template #link="{ content }">
            <promo-page-link :path="$options.testingAgreementPath" target="_blank">{{
              content
            }}</promo-page-link>
          </template>
        </gl-sprintf>
      </template>
    </gl-form-checkbox>
    <gl-popover v-if="disabledCheckbox" target="duo-experiment-checkbox-label">
      <template #title>{{ s__('AiPowered|Setting unavailable') }}</template>
      <span data-testid="duo-experiment-popover">
        {{
          s__(
            'AiPowered|When GitLab Duo is not available, experiment and beta features cannot be turned on.',
          )
        }}
      </span>
    </gl-popover>
  </div>
</template>
