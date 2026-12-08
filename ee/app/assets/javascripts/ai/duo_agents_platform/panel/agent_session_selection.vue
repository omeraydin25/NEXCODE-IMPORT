<script>
import { GlEmptyState, GlSprintf } from '@gitlab/ui';
import emptyStateIllustrationPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-session-inbox-md.svg';
import { fetchCommitSessions } from 'ee/commit/commit_sessions_list';
import { createAlert } from '~/alert';
import { truncateSha } from '~/lib/utils/text_utility';
import { s__ } from '~/locale';
import AgentSessionInboxTab from './agent_session_inbox_tab.vue';

export default {
  name: 'AgentSessionSelection',
  components: {
    AgentSessionInboxTab,
    GlEmptyState,
    GlSprintf,
  },
  data() {
    return {
      workflows: [],
      isLoading: false,
    };
  },
  computed: {
    ids() {
      return String(this.$route.params.ids ?? '')
        .split(',')
        .filter((id) => /^\d+$/.test(id));
    },
    shortSha() {
      const { commitSha } = this.$route.params;
      return commitSha ? truncateSha(commitSha) : '';
    },
  },
  watch: {
    ids: {
      handler: 'loadSessions',
      immediate: true,
    },
  },
  methods: {
    async loadSessions() {
      const { ids } = this;
      this.workflows = [];
      if (!ids.length) {
        this.isLoading = false;
        return;
      }

      this.isLoading = true;
      try {
        const workflows = await fetchCommitSessions(ids);
        // Another commit's sessions may have opened while this request was running.
        if (ids === this.ids) this.workflows = workflows;
      } catch (error) {
        if (ids === this.ids) {
          createAlert({
            message: s__('DuoAgentsPlatform|Failed to fetch workflows'),
            captureError: true,
            error,
          });
        }
      } finally {
        if (ids === this.ids) this.isLoading = false;
      }
    },
  },
  pageInfo: {},
  emptyStateIllustrationPath,
};
</script>

<template>
  <div class="gl-flex gl-grow gl-flex-col">
    <p
      v-if="shortSha"
      class="gl-mb-0 gl-px-4 gl-pt-4 gl-text-sm gl-text-subtle"
      data-testid="agent-session-selection-commit"
    >
      <gl-sprintf :message="s__('DuoAgentsPlatform|Showing sessions for commit %{sha}')">
        <template #sha>
          <code>{{ shortSha }}</code>
        </template>
      </gl-sprintf>
    </p>
    <agent-session-inbox-tab
      testid-prefix="agent-session-selection"
      :workflows="workflows"
      :page-info="$options.pageInfo"
      :loading="isLoading"
      :show-empty-state="!isLoading && workflows.length === 0"
    >
      <template #empty-state>
        <gl-empty-state
          :svg-path="$options.emptyStateIllustrationPath"
          :svg-height="72"
          content-class="gl-text-balance"
        >
          <template #title>
            <h4 class="gl-heading-4 gl-m-0">
              {{ s__('DuoAgentsPlatform|No sessions to show for this commit') }}
            </h4>
          </template>
        </gl-empty-state>
      </template>
    </agent-session-inbox-tab>
  </div>
</template>
