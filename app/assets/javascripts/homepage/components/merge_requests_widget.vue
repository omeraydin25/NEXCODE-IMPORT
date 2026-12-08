<script>
import { GlBadge, GlSkeletonLoader, GlTab, GlTabs } from '@gitlab/ui';
import { n__ } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { HOMEPAGE_MARK_MERGE_REQUESTS_LOADED } from '~/performance/constants';
import {
  TRACKING_PROPERTY_ASSIGNED_TO_YOU,
  TRACKING_PROPERTY_REVIEW_REQUESTED,
} from '../tracking_constants';
import mergeRequestsWidgetQuery from '../graphql/queries/merge_requests_widget.query.graphql';
import { markHomepageWidgetLoaded } from '../utils/performance';
import BaseWidget from './base_widget.vue';
import MergeRequestsWidgetList from './merge_requests_widget_list.vue';

const N_SKELETON_ROWS = 4;

export default {
  name: 'MergeRequestsWidget',
  components: {
    BaseWidget,
    GlBadge,
    GlSkeletonLoader,
    GlTab,
    GlTabs,
    MergeRequestsWidgetList,
  },
  data() {
    return {
      mergeRequests: null,
      hasError: false,
    };
  },
  apollo: {
    mergeRequests: {
      query: mergeRequestsWidgetQuery,
      update({ currentUser }) {
        markHomepageWidgetLoaded(HOMEPAGE_MARK_MERGE_REQUESTS_LOADED);

        return {
          assigned: currentUser?.assignedMergeRequests ?? { count: 0, nodes: [] },
          reviewRequested: currentUser?.reviewRequestedMergeRequests ?? { count: 0, nodes: [] },
        };
      },
      error(error) {
        this.hasError = true;
        Sentry.captureException(error);
        markHomepageWidgetLoaded(HOMEPAGE_MARK_MERGE_REQUESTS_LOADED);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.mergeRequests.loading;
    },
    assigned() {
      return this.mergeRequests?.assigned ?? { count: 0, nodes: [] };
    },
    reviewRequested() {
      return this.mergeRequests?.reviewRequested ?? { count: 0, nodes: [] };
    },
  },
  methods: {
    reload() {
      this.hasError = false;
      this.$apollo.queries.mergeRequests.refetch();
    },
    countSrText(count) {
      return n__('%d merge request', '%d merge requests', count);
    },
  },
  trackingPropertyAssignedToYou: TRACKING_PROPERTY_ASSIGNED_TO_YOU,
  trackingPropertyReviewRequested: TRACKING_PROPERTY_REVIEW_REQUESTED,
  N_SKELETON_ROWS,
};
</script>

<template>
  <base-widget
    class="homepage-merge-requests-widget"
    data-testid="homepage-merge-requests-widget"
    @visible="reload"
  >
    <h2 class="gl-heading-4 gl-mb-2">{{ s__('HomePageMergeRequestsWidget|Merge requests') }}</h2>

    <p v-if="hasError" class="gl-mb-0" data-testid="error-message">
      {{
        s__(
          'HomePageMergeRequestsWidget|Could not load your merge requests. Refresh the page to try again.',
        )
      }}
    </p>

    <div v-else-if="isLoading" class="gl-flex gl-flex-col gl-gap-5" data-testid="loading-state">
      <gl-skeleton-loader v-for="i in $options.N_SKELETON_ROWS" :key="i" :lines="3" />
    </div>

    <gl-tabs v-else nav-class="gl-flex-nowrap" content-class="!gl-pb-0">
      <gl-tab>
        <template #title>
          {{ s__('HomePageMergeRequestsWidget|Assigned to you') }}
          <gl-badge
            class="gl-tab-counter-badge"
            variant="neutral"
            aria-hidden="true"
            data-testid="tab-count"
            >{{ assigned.count }}</gl-badge
          >
          <span class="gl-sr-only">{{ countSrText(assigned.count) }}</span>
        </template>
        <merge-requests-widget-list
          :merge-requests="assigned.nodes"
          :empty-text="s__('HomePageMergeRequestsWidget|No merge requests assigned to you.')"
          :tracking-property="$options.trackingPropertyAssignedToYou"
          data-testid="assigned-list"
        />
      </gl-tab>

      <gl-tab>
        <template #title>
          {{ __('Review requested') }}
          <gl-badge
            class="gl-tab-counter-badge"
            variant="neutral"
            aria-hidden="true"
            data-testid="tab-count"
            >{{ reviewRequested.count }}</gl-badge
          >
          <span class="gl-sr-only">{{ countSrText(reviewRequested.count) }}</span>
        </template>
        <merge-requests-widget-list
          :merge-requests="reviewRequested.nodes"
          :empty-text="s__('HomePageMergeRequestsWidget|No merge requests to review.')"
          :tracking-property="$options.trackingPropertyReviewRequested"
          show-author
          data-testid="review-requested-list"
        />
      </gl-tab>
    </gl-tabs>
  </base-widget>
</template>
