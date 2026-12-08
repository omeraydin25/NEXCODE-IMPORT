<script>
import { GlAlert, GlLoadingIcon } from '@gitlab/ui';
import overviewQuery from '../queries/mr_ai_overview.query.graphql';
import mergeStatusSubscription from '../queries/mr_ai_overview.subscription.graphql';
import reviewersSubscription from '../queries/mr_ai_overview_reviewers.subscription.graphql';
import DescriptionPanel from './description_panel.vue';
import DiscussionsPanel from './discussions_panel.vue';
import MergeReadiness from './merge_readiness.vue';
import MetadataPanel from './metadata_panel.vue';
import ReviewersPanel from './reviewers_panel.vue';

export default {
  name: 'AiOverviewApp',
  components: {
    DescriptionPanel,
    DiscussionsPanel,
    GlAlert,
    GlLoadingIcon,
    MergeReadiness,
    MetadataPanel,
    ReviewersPanel,
  },
  inject: ['projectPath', 'iid'],
  data() {
    return {
      mergeRequest: null,
      hasError: false,
    };
  },
  apollo: {
    mergeRequest: {
      query: overviewQuery,
      variables() {
        return { projectPath: this.projectPath, iid: this.iid };
      },
      update: (data) => data?.project?.mergeRequest,
      error() {
        this.hasError = true;
      },
      subscribeToMore: [mergeStatusSubscription, reviewersSubscription].map((document) => ({
        document,
        skip() {
          return !this.mergeRequest?.id;
        },
        variables() {
          return { issuableId: this.mergeRequest?.id };
        },
      })),
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.mergeRequest.loading;
    },
  },
  methods: {
    retry() {
      this.hasError = false;
      this.$apollo.queries.mergeRequest.refetch();
    },
  },
};
</script>

<template>
  <div class="gl-py-5">
    <h2 class="gl-sr-only">{{ s__('AiOverview|AI Overview') }}</h2>

    <gl-alert
      v-if="hasError"
      variant="danger"
      :title="s__('AiOverview|Could not load this merge request')"
      :primary-button-text="s__('AiOverview|Retry')"
      :dismissible="false"
      @primary-action="retry"
    />

    <div v-else-if="isLoading" class="gl-flex gl-justify-center gl-py-6">
      <gl-loading-icon size="lg" />
    </div>

    <div v-else-if="mergeRequest" class="ai-overview-body gl-grid gl-gap-x-7 gl-gap-y-5">
      <!-- MAIN COLUMN -->
      <div class="gl-flex gl-min-w-0 gl-flex-col gl-gap-5">
        <merge-readiness :merge-request="mergeRequest" />
        <description-panel :merge-request="mergeRequest" />
        <discussions-panel :merge-request="mergeRequest" />
      </div>

      <!-- SIDEBAR -->
      <div class="gl-flex gl-flex-col gl-gap-5">
        <reviewers-panel :merge-request="mergeRequest" />
        <metadata-panel />
      </div>
    </div>
  </div>
</template>
