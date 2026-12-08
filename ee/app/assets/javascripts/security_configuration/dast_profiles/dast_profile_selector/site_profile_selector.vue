<script>
import { GlButton, GlLink, GlSprintf } from '@gitlab/ui';
import SiteProfileSummary from 'ee/security_configuration/dast_profiles/dast_profile_selector/site_profile_summary.vue';

import { s__ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import EmptyState from 'ee/security_configuration/dast_profiles/dast_profile_selector/empty_state.vue';

const SCANNER_PROFILE_INFO = helpPagePath('user/application_security/dast/profiles', {
  anchor: 'site-profile',
});

export default {
  name: 'DastSiteProfileSelector',
  SCANNER_PROFILE_INFO,
  components: {
    EmptyState,
    GlButton,
    GlLink,
    GlSprintf,
    SiteProfileSummary,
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
    hasSiteProfileSelector() {
      return Boolean(this.selectedProfile);
    },
    actionButtonText() {
      return this.hasSiteProfileSelector
        ? s__('DastProfiles|Change site profile')
        : s__('DastProfiles|Select site profile');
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
        {{ s__('DastProfiles|Site profile') }}
      </h4>
      <p>
        <gl-sprintf
          :message="
            s__(
              'DastProfiles|A site profile defines the attributes and configuration details of your deployed application, website, or API. %{linkStart}Learn more%{linkEnd}.',
            )
          "
        >
          <template #link="{ content }">
            <gl-link :href="$options.SCANNER_PROFILE_INFO">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </p>
    </div>

    <empty-state v-if="!hasSiteProfileSelector" class="gl-mb-4">
      <template #header>
        {{ s__('DastProfiles|No site profile selected') }}
      </template>
      <template #content>
        {{ s__('DastProfiles|Select a site profile to run a DAST scan') }}
      </template>
    </empty-state>

    <site-profile-summary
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
