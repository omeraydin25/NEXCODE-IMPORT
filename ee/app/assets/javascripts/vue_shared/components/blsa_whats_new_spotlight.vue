<script>
import { GlAlert, GlButton, GlLink } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { InternalEvents } from '~/tracking';
import UserGroupCalloutDismisser from '~/vue_shared/components/user_group_callout_dismisser.vue';

const EARLY_ACCESS_FORM_URL = 'https://about.gitlab.com/early-access-preview/#form';

export default {
  name: 'BlsaWhatsNewSpotlight',
  components: {
    GlAlert,
    GlButton,
    GlLink,
    UserGroupCalloutDismisser,
  },
  mixins: [InternalEvents.mixin()],
  inject: ['rootGroupId'],
  props: {
    canAct: {
      type: Boolean,
      required: true,
    },
  },
  learnMoreHelpPath: helpPagePath('user/application_security/business_logic_scanning/_index'),
  earlyAccessFormUrl: EARLY_ACCESS_FORM_URL,
  mounted() {
    if (this.$refs.dismisser?.shouldShowCallout) {
      this.trackEvent('view_blsa_whats_new_spotlight');
    }
  },
  methods: {
    onRequestEarlyAccessClick() {
      this.trackEvent('click_request_early_access_blsa_spotlight');
    },
    onLearnMoreClick() {
      this.trackEvent('click_learn_more_blsa_spotlight');
    },
    onDismiss(dismiss) {
      this.trackEvent('hide_blsa_whats_new_spotlight');
      dismiss();
    },
  },
};
</script>

<template>
  <user-group-callout-dismisser
    ref="dismisser"
    feature-name="blsa_mythos_access_spotlight"
    :group-id="rootGroupId"
    skip-query
  >
    <template #default="{ dismiss, shouldShowCallout }">
      <gl-alert
        v-if="shouldShowCallout"
        variant="info"
        :title="s__('SecurityConfiguration|Business Logic Security Analyzer')"
        data-testid="blsa-whats-new-spotlight"
        @dismiss="onDismiss(dismiss)"
      >
        <p class="gl-mb-0">
          {{
            s__(
              `SecurityConfiguration|Finds authorization and business-logic vulnerabilities that rule-based SAST can't and reports them where you already triage. Open beta for Ultimate groups on GitLab.com: a group Owner turns it on under Experiment and beta features. It's the only GitLab capability built on Anthropic's Claude Mythos, and Mythos access is enabled per group on request. Scans use GitLab Credits.`,
            )
          }}
          <gl-link :href="$options.learnMoreHelpPath" @click="onLearnMoreClick">{{
            s__('SecurityConfiguration|Learn more')
          }}</gl-link>
        </p>
        <p
          v-if="!canAct"
          class="gl-mb-0 gl-mt-2 gl-text-subtle"
          data-testid="blsa-spotlight-no-permission"
        >
          {{
            s__(
              'SecurityConfiguration|You can still request access — a group Owner enables it once approved.',
            )
          }}
        </p>
        <template #actions>
          <gl-button
            category="primary"
            variant="confirm"
            :href="$options.earlyAccessFormUrl"
            target="_blank"
            data-testid="blsa-spotlight-request-access"
            @click="onRequestEarlyAccessClick"
          >
            {{ s__('SecurityConfiguration|Request Claude Mythos access') }}
          </gl-button>
        </template>
      </gl-alert>
    </template>
  </user-group-callout-dismisser>
</template>
