<script>
import { GlEmptyState, GlSprintf, GlLink, GlButton } from '@gitlab/ui';
import emptyStateSvgPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-secure-md.svg?url';
import { helpPagePath } from '~/helpers/help_page_helper';
import ExperimentHeader from './experiment_header.vue';

export default {
  name: 'EmptyState',
  components: {
    GlEmptyState,
    GlSprintf,
    GlLink,
    GlButton,
    ExperimentHeader,
  },
  emits: ['primary-action'],
  methods: {
    handlePrimaryButtonAction() {
      this.$emit('primary-action');
    },
  },
  emptyStateSvgPath,
  learnMoreLink: helpPagePath('user/application_security/secret_detection/_index'),
};
</script>

<template>
  <div>
    <experiment-header />
    <gl-empty-state
      :title="s__('SecretDetection|No exclusions yet')"
      :svg-path="$options.emptyStateSvgPath"
    >
      <template #description>
        <span class="gl-text-lg gl-leading-24">
          <gl-sprintf
            :message="
              s__(
                'SecretDetection|Use secret detection exclusions to specify file paths, raw values, and regex that should be excluded by secret detection in this project. %{linkStart}Learn more.%{linkEnd}',
              )
            "
          >
            <template #link="{ content }">
              <gl-link :href="$options.learnMoreLink">{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </span>
      </template>

      <template #actions>
        <gl-button variant="confirm" class="gl-mt-3" @click="handlePrimaryButtonAction">
          {{ s__('SecretDetection|Add exclusion') }}
        </gl-button>
      </template>
    </gl-empty-state>
  </div>
</template>
