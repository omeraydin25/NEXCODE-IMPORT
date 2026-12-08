<script>
import { GlCard, GlDashboardPanel, GlLink, GlLoadingIcon, GlAlert } from '@gitlab/ui';
import { __ } from '~/locale';

export default {
  name: 'DashboardListCard',
  components: {
    GlCard,
    GlDashboardPanel,
    GlLink,
    GlLoadingIcon,
    GlAlert,
  },
  inject: {
    // Set by the dashboard when the GA layout is on: render as a Pajamas dashboard panel.
    aiGovernanceGaLayout: { default: false },
  },
  props: {
    title: {
      type: String,
      required: true,
    },
    // Shown under the title in the GA layout, for cards that follow the date range.
    subtitle: {
      type: String,
      required: false,
      default: '',
    },
    viewAllText: {
      type: String,
      required: false,
      default: '',
    },
    viewAllHref: {
      type: String,
      required: false,
      default: null,
    },
    viewAllLabel: {
      type: String,
      required: false,
      default: '',
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    errorText: {
      type: String,
      required: false,
      default: '',
    },
    isEmpty: {
      type: Boolean,
      required: false,
      default: false,
    },
    emptyText: {
      type: String,
      required: false,
      default: '',
    },
    // Set by cards that cannot honour the dashboard date range, to state the
    // window they do use. Not shown in the GA layout, which has no such notes.
    footnote: {
      type: String,
      required: false,
      default: '',
    },
    // Card name sent as the label of the card link click event. Leave empty to
    // keep the view-all link untracked.
    trackingLabel: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    viewAllTrackingAttrs() {
      if (!this.trackingLabel) return {};

      return {
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': this.trackingLabel,
        'data-event-property': 'view_all',
      };
    },
  },
  i18n: {
    viewAllShort: __('View all'),
  },
};
</script>

<template>
  <gl-dashboard-panel
    v-if="aiGovernanceGaLayout"
    :title="title"
    :subtitle="subtitle"
    title-tag="h3"
    class="gl-h-full"
    data-testid="dashboard-list-panel"
  >
    <template v-if="$slots['title-badge']" #filters>
      <slot name="title-badge"></slot>
    </template>
    <template #body>
      <gl-loading-icon v-if="loading" size="md" class="gl-my-6" />
      <gl-alert v-else-if="errorText" variant="danger" :dismissible="false">
        {{ errorText }}
      </gl-alert>
      <div
        v-else-if="isEmpty"
        class="gl-p-5 gl-text-center gl-text-subtle"
        data-testid="empty-state"
      >
        <slot name="empty">{{ emptyText }}</slot>
      </div>
      <slot v-else-if="$slots.table" name="table"></slot>
      <ul v-else class="-gl-mx-4 gl-my-0 gl-list-none gl-p-0">
        <slot></slot>
      </ul>
    </template>
    <template v-if="viewAllHref" #footer>
      <div
        class="gl-flex gl-items-center gl-justify-end gl-gap-3 gl-pt-3"
        :class="{ 'gl-border-t': !$slots.table || loading || errorText || isEmpty }"
      >
        <gl-link
          v-if="viewAllHref"
          v-bind="viewAllTrackingAttrs"
          :href="viewAllHref"
          :aria-label="viewAllLabel ? null : viewAllText"
          class="gl-shrink-0 gl-text-sm"
          data-testid="view-all-link"
        >
          {{ viewAllLabel || $options.i18n.viewAllShort }}
        </gl-link>
      </div>
    </template>
  </gl-dashboard-panel>
  <gl-card v-else body-class="gl-p-0">
    <template #header>
      <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
        <div class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
          <h2 class="gl-m-0 gl-text-base gl-font-bold">{{ title }}</h2>
          <slot name="title-badge"></slot>
        </div>
        <gl-link
          v-if="viewAllHref"
          v-bind="viewAllTrackingAttrs"
          :href="viewAllHref"
          :aria-label="viewAllText"
          class="gl-shrink-0"
          data-testid="view-all-link"
        >
          {{ $options.i18n.viewAllShort }}
        </gl-link>
      </div>
    </template>

    <gl-loading-icon v-if="loading" size="md" class="gl-my-6" />
    <gl-alert v-else-if="errorText" variant="danger" :dismissible="false" class="gl-m-3">
      {{ errorText }}
    </gl-alert>
    <div v-else-if="isEmpty" class="gl-p-5 gl-text-center gl-text-subtle" data-testid="empty-state">
      <slot name="empty">{{ emptyText }}</slot>
    </div>
    <ul v-else class="gl-m-0 gl-list-none gl-p-0">
      <slot></slot>
    </ul>

    <template v-if="footnote" #footer>
      <span class="gl-text-sm gl-text-subtle" data-testid="card-footnote">{{ footnote }}</span>
    </template>
  </gl-card>
</template>
