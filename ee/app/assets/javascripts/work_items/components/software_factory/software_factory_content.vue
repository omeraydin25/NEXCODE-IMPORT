<script>
import { GlAlert } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { STATE_CLOSED } from '~/work_items/constants';
import {
  findDevelopmentWidget,
  findHierarchyWidget,
  findLabelsWidget,
  findStatusWidget,
} from '~/work_items/utils';
import { findWorkplanWidget } from 'ee/work_items/utils';
import getDuoAgentSessionsOnMergeRequestQuery from 'ee/ai/shared/widgets/graphql/get_duo_agent_sessions_on_merge_request.query.graphql';
import { workItemAgentSessionsQueryOptions } from 'ee/ai/shared/widgets/work_item_agent_sessions_query';
import workItemClosingMergeRequestsQuery from './graphql/work_item_closing_merge_requests.query.graphql';
import SoftwareFactoryWorkPlan from './software_factory_work_plan.vue';
import {
  BUILD_MERGE_REQUEST_STATES,
  SESSION_SOURCE_MERGE_REQUEST,
  SESSION_SOURCE_WORK_ITEM,
  STAGE_DEFINITIONS,
  STAGE_STATUS_ACTIVE,
  STAGE_STATUS_DONE,
} from './constants';
import {
  buildStages,
  groupSessionsByStage,
  hasRunningSession,
  isWorkplanSession,
  withStepProgress,
  withWorkplanWritten,
} from './utils';

export default {
  name: 'SoftwareFactoryContent',
  components: {
    GlAlert,
    SoftwareFactoryWorkPlan,
  },
  props: {
    workItem: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      workItemSessions: [],
      closingMergeRequests: [],
      mergeRequestSessions: [],
      hasWorkItemError: false,
      hasMergeRequestError: false,
    };
  },
  apollo: {
    workItemSessions: {
      ...workItemAgentSessionsQueryOptions(),
      error(error) {
        this.hasWorkItemError = true;
        Sentry.captureException(error);
      },
    },
    closingMergeRequests: {
      query: workItemClosingMergeRequestsQuery,
      variables() {
        return { id: this.workItemId };
      },
      skip() {
        return this.hasChildItems;
      },
      update(data) {
        return (findDevelopmentWidget(data?.workItem)?.closingMergeRequests?.nodes ?? [])
          .map(({ mergeRequest }) => mergeRequest)
          .filter(Boolean);
      },
      result({ error }) {
        if (error) return;
        this.fetchMergeRequestSessions();
      },
      error(error) {
        this.hasMergeRequestError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    workItemId() {
      return this.workItem.id;
    },
    workItemStatusName() {
      return findStatusWidget(this.workItem)?.status?.name;
    },
    isWorkItemClosed() {
      return this.workItem.state === STATE_CLOSED;
    },
    hasChildItems() {
      return Boolean(findHierarchyWidget(this.workItem)?.hasChildren);
    },
    hasWorkplan() {
      return Boolean(findWorkplanWidget(this.workItem)?.hasContent);
    },
    hasLabels() {
      return (findLabelsWidget(this.workItem)?.labels?.nodes?.length ?? 0) > 0;
    },
    isWorkplanWritten() {
      return (
        this.hasWorkplan && !hasRunningSession(this.workItemSessions.filter(isWorkplanSession))
      );
    },
    stages() {
      let stages = this.isWorkItemClosed
        ? STAGE_DEFINITIONS.map((definition) => ({ ...definition, status: STAGE_STATUS_DONE }))
        : buildStages(STAGE_DEFINITIONS, this.workItemStatusName);

      if (this.isWorkplanWritten) stages = withWorkplanWritten(stages);

      return withStepProgress(stages, {
        mergeRequests: this.closingMergeRequests,
        hasWorkplan: this.hasWorkplan,
        hasLabels: this.hasLabels,
        isWorkItemClosed: this.isWorkItemClosed,
      });
    },
    currentStageKey() {
      return this.stages.find(({ status }) => status === STAGE_STATUS_ACTIVE)?.key;
    },
    sessionsByStage() {
      return groupSessionsByStage(
        [
          { source: SESSION_SOURCE_WORK_ITEM, sessions: this.workItemSessions },
          { source: SESSION_SOURCE_MERGE_REQUEST, sessions: this.mergeRequestSessions },
        ],
        this.currentStageKey,
      );
    },
    hasError() {
      return this.hasWorkItemError || this.hasMergeRequestError;
    },
  },
  methods: {
    // `MergeRequest.duoWorkflows` resolves for one merge request per request, so each one needs
    // its own HTTP request: batching them fails every query after the first.
    async fetchMergeRequestSessions() {
      this.requestId = (this.requestId ?? 0) + 1;
      const { requestId } = this;

      const results = await Promise.allSettled(
        this.closingMergeRequests
          .filter(({ state }) => BUILD_MERGE_REQUEST_STATES.includes(state))
          .map((mergeRequest) =>
            this.$apollo.query({
              query: getDuoAgentSessionsOnMergeRequestQuery,
              variables: { projectPath: mergeRequest.project.fullPath, iid: mergeRequest.iid },
            }),
          ),
      );

      if (requestId !== this.requestId) return;

      this.hasMergeRequestError = false;
      this.mergeRequestSessions = results.flatMap((result) => {
        if (result.status === 'rejected') {
          this.hasMergeRequestError = true;
          Sentry.captureException(result.reason);
          return [];
        }
        return result.value?.data?.project?.mergeRequest?.duoWorkflows?.nodes ?? [];
      });
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-4">
    <gl-alert
      v-if="hasError"
      variant="danger"
      :dismissible="false"
      data-testid="software-factory-sessions-error"
    >
      {{ s__('DuoAgentPlatform|Failed to load agent sessions for this work item.') }}
    </gl-alert>
    <software-factory-work-plan
      :stages="stages"
      :sessions-by-stage="sessionsByStage"
      :has-child-items="hasChildItems"
    />
  </div>
</template>
