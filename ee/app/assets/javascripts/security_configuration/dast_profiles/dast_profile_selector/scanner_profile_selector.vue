<script>
import { GlButton, GlLink, GlSprintf } from '@gitlab/ui';
import ScannerProfileSummary from 'ee/security_configuration/dast_profiles/dast_profile_selector/scanner_profile_summary.vue';

import { s__ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import EmptyState from 'ee/security_configuration/dast_profiles/dast_profile_selector/empty_state.vue';

const SCANNER_PROFILE_INFO = helpPagePath('user/application_security/dast/profiles', {
  anchor: 'scanner-profile',
});

export default {
  name: 'DastScannerProfileSelector',
  SCANNER_PROFILE_INFO,
  components: {
    EmptyState,
    GlButton,
    GlLink,
    GlSprintf,
    ScannerProfileSummary,
  },
  props: {
    selectedProfile: {
      type: Object,
      required: false,
      default: null,
    },
    profileIdInUse: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['edit', 'open-drawer'],
  computed: {
    hasScannerProfileSelector() {
      return Boolean(this.selectedProfile);
    },
    actionButtonText() {
      return this.hasScannerProfileSelector
        ? s__('DastProfiles|Change scanner profile')
        : s__('DastProfiles|Select scanner profile');
    },
    isProfileInUse() {
      return this.selectedProfile?.id === this.profileIdInUse;
    },
  },

  methods: {
    openDrawer() {
      this.$emit('open-drawer');
    },
  },
};
</script>

<template>
  <div>
    <div class="gl-mb-4">
      <h4 class="gl-mb-2 gl-mt-0 gl-text-lg">
        {{ s__('DastProfiles|Scanner profile') }}
      </h4>
      <p>
        <gl-sprintf
          :message="
            s__(
              'DastProfiles|A scanner profile defines the configuration details of a security scanner. %{linkStart}Learn more%{linkEnd}.',
            )
          "
        >
          <template #link="{ content }">
            <gl-link :href="$options.SCANNER_PROFILE_INFO">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </p>
    </div>

    <empty-state v-if="!hasScannerProfileSelector" class="gl-mb-4">
      <template #header>
        {{ s__('DastProfiles|No scanner profile selected') }}
      </template>
      <template #content>
        {{ s__('DastProfiles|Select a scanner profile to run a DAST scan') }}
      </template>
    </empty-state>

    <scanner-profile-summary
      v-else
      :profile="selectedProfile"
      :is-profile-in-use="isProfileInUse"
      class="gl-mb-4"
      @edit="$emit('edit')"
    />

    <gl-button
      data-testid="select-profile-action-btn"
      variant="confirm"
      category="secondary"
      @click="openDrawer"
    >
      {{ actionButtonText }}
    </gl-button>
  </div>
</template>
