<script>
import { GlButton } from '@gitlab/ui';
import markUrl from 'ee_images/rebased/mark.svg?url';
import { InternalEvents } from '~/tracking';
import UserCalloutDismisser from '~/vue_shared/components/user_callout_dismisser.vue';

export default {
  name: 'RebasedPromo',
  components: {
    GlButton,
    RebasedShimmer: () => import('./rebased_shimmer.vue'),
    UserCalloutDismisser,
  },
  mixins: [InternalEvents.mixin()],
  props: {
    placement: {
      type: String,
      required: true,
      validator: (value) => ['homepage', 'profile'].includes(value),
    },
  },
  mounted() {
    this.trackEvent('view_rebased_2026_promo', { label: this.placement });
  },
  methods: {
    onViewClick() {
      this.trackEvent('click_rebased_2026_promo', { label: this.placement });
    },
    onDismiss(dismiss) {
      this.trackEvent('dismiss_rebased_2026_promo', { label: this.placement });
      dismiss();
    },
  },
  markUrl,
};
</script>

<template>
  <user-callout-dismisser feature-name="rebased_2026_promo" skip-query>
    <template #default="{ dismiss, shouldShowCallout }">
      <section
        v-if="shouldShowCallout"
        class="rebased-promo gl-border gl-relative gl-flex gl-items-center gl-justify-between gl-gap-3 gl-overflow-hidden gl-rounded-lg gl-p-5"
        :class="{ 'gl-mb-4 gl-mt-2': placement === 'profile' }"
        data-testid="rebased-promo"
      >
        <rebased-shimmer
          class="gl-pointer-events-none gl-absolute gl-left-0 gl-top-0 gl-h-full gl-w-full"
        />
        <div class="rebased-promo-scrim gl-pointer-events-none gl-absolute gl-inset-0"></div>
        <div class="gl-relative gl-flex gl-flex-col gl-gap-3">
          <h2 class="gl-heading-4 gl-m-0">{{ s__('Rebased|Rebased 2026') }}</h2>
          <p class="gl-m-0">
            {{ s__('Rebased|Your year, one bright point at a time') }}
          </p>
          <div class="gl-mt-2 gl-flex gl-flex-wrap gl-items-center gl-gap-4">
            <gl-button
              href="https://rebased.gitlab.com/"
              variant="confirm"
              data-testid="rebased-promo-view-button"
              @click="onViewClick"
            >
              {{ s__('Rebased|View your year') }}
            </gl-button>
            <gl-button
              variant="link"
              data-testid="rebased-promo-dismiss-button"
              @click="onDismiss(dismiss)"
            >
              {{ __('Dismiss') }}
            </gl-button>
          </div>
        </div>
        <img
          :src="$options.markUrl"
          :alt="''"
          width="64"
          height="64"
          class="gl-relative gl-shrink-0"
        />
      </section>
    </template>
  </user-callout-dismisser>
</template>
