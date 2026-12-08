<script>
import { STATUS_MERGED, STATUS_OPEN } from '~/issues/constants';
import { getCurrentUser } from '~/lib/utils/common_utils';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import DuoWorkflowAction from './duo_workflow_action.vue';

export default {
  name: 'DuoWorkItemToMrUpdateAction',
  components: {
    DuoWorkflowAction,
  },
  mixins: [glListenersMixin],
  // The same privileges as `Implement`, so Duo can still run the tests when it updates the work.
  agentPrivileges: [1, 2, 3, 4, 5],
  props: {
    projectPath: {
      type: String,
      required: true,
    },
    workItemIid: {
      type: [String, Number],
      required: true,
    },
    workItemWebUrl: {
      type: String,
      required: true,
    },
    mergeRequests: {
      type: Array,
      required: true,
    },
    source: {
      type: String,
      required: false,
      default: 'work_item_update_implementation',
    },
  },
  computed: {
    goal() {
      const username = getCurrentUser()?.username ?? '';
      /* eslint-disable @gitlab/require-i18n-strings -- LLM prompt content sent to Duo Developer agent, not user-facing UI */
      const mergeRequestLines = this.mergeRequests.map(
        ({ iid, state, sourceBranch }) =>
          `- !${iid} (${state === STATUS_MERGED ? 'merged' : 'open'}), source branch \`${sourceBranch}\``,
      );

      return [
        `@${username} asked you to update the implementation of the following work item: ${this.workItemWebUrl}`,
        '',
        'The work item has an agent_plan widget containing a workplan authored for you. Treat that plan as the primary specification. If the work item has no workplan, use its description instead.',
        '',
        'The work item is already implemented in these merge requests:',
        ...mergeRequestLines,
        '',
        'Fetch the work item and each merge request, and compare the plan with what the merge requests change. Then:',
        '',
        '1. For each open merge request, make the changes it still needs on its source branch. Commit and push to that same branch. Do not create a new branch and do not open a new merge request for this work.',
        '2. If work that the plan changes is in a merged merge request, open a new merge request for that change.',
        '3. Do not change the reviewers or assignees of any merge request.',
        '4. After you push to a merge request, add a comment on it that summarizes what you changed and why.',
        '5. If nothing needs to change, add a comment on the work item that says so, and do not push anything.',
        '',
        `When you have finished, @mention @${username} in a comment on the work item to notify them.`,
      ].join('\n');
      /* eslint-enable @gitlab/require-i18n-strings */
    },
    // A session checks out one branch, so start on the first open merge request. The goal lists the others.
    sourceBranch() {
      return this.mergeRequests.find(({ state }) => state === STATUS_OPEN)?.sourceBranch ?? '';
    },
  },
};
</script>
<template>
  <duo-workflow-action
    render-as="dropdown-item"
    :project-path="projectPath"
    :goal="goal"
    workflow-definition="developer/v1"
    :agent-privileges="$options.agentPrivileges"
    :work-item-iid="workItemIid"
    :source-branch="sourceBranch"
    :source="source"
    v-bind="$attrs"
    v-on="glListeners()"
  >
    <slot>{{ s__('DuoAgentPlatform|Update implementation') }}</slot>
  </duo-workflow-action>
</template>
