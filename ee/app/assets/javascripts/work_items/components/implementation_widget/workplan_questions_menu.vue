<script>
import { GlDisclosureDropdown, GlTooltipDirective } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { createAlert } from '~/alert';
import { s__ } from '~/locale';
import toast from '~/vue_shared/plugins/global_toast';
import workItemNoteQuery from '~/work_items/graphql/notes/work_item_note.query.graphql';
import { findWorkplanWidget } from 'ee/work_items/utils';
import { resolveDuoQuestionDecisionOrThrow } from 'ee/work_items/utils/duo_question_decision';
import workItemAgentPlanQuery from 'ee/work_items/graphql/work_item_agent_plan.query.graphql';
import workItemResolveWorkplanQuestionsMutation from 'ee/work_items/graphql/work_item_resolve_workplan_questions.mutation.graphql';

export default {
  name: 'WorkplanQuestionsMenu',
  components: {
    GlDisclosureDropdown,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    workItemId: {
      type: String,
      required: true,
    },
    workItemIid: {
      type: String,
      required: true,
    },
    workItemFullPath: {
      type: String,
      required: true,
    },
    questions: {
      type: Array,
      required: true,
    },
  },
  emits: ['resolved'],
  data() {
    return {
      isResolving: false,
      isDropdownVisible: false,
    };
  },
  computed: {
    tooltipTitle() {
      return this.isDropdownVisible ? '' : s__('AgentPlan|Question actions');
    },
    items() {
      return [
        {
          text: s__('AgentPlan|Resolve all questions'),
          action: this.resolveAllQuestions,
          extraAttrs: {
            'data-testid': 'resolve-all-questions-item',
          },
        },
      ];
    },
  },
  methods: {
    async resolveAllQuestions() {
      if (this.isResolving) return;

      this.$refs.dropdown.close();
      const openNoteIds = this.questions
        .filter(({ answered }) => !answered)
        .map(({ noteId }) => noteId);

      this.isResolving = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: workItemResolveWorkplanQuestionsMutation,
          variables: { input: { id: this.workItemId } },
        });
        const { errors } = data.workItemResolveWorkplanQuestions;
        if (errors.length) {
          createAlert({
            message: s__('AgentPlan|Could not resolve the questions. Try again.'),
            captureError: true,
            error: new Error(errors.join('\n')),
          });
          return;
        }

        const { threads, hasRefreshErrors } = await this.refreshQuestionThreads(openNoteIds);
        const hasDecisionErrors = await this.resolveQuestionDecisions(threads);
        const plan = await this.fetchPlan();
        this.reportOutcome(
          plan ? findWorkplanWidget(plan.data.workItem)?.openQuestionsCount : null,
          hasRefreshErrors || hasDecisionErrors,
        );
        if (plan) {
          this.$apollo.getClient().writeQuery(plan);
        }
      } catch (error) {
        createAlert({
          message: s__('AgentPlan|Could not resolve the questions. Try again.'),
          captureError: true,
          error,
        });
      } finally {
        this.isResolving = false;
      }
    },
    reportOutcome(openQuestionsCount, hasDecisionLogErrors) {
      if (openQuestionsCount > 0) {
        createAlert({
          message: s__(
            'AgentPlan|Some questions could not be resolved. Try again, or resolve them in their threads.',
          ),
        });
        return;
      }

      if (hasDecisionLogErrors) {
        createAlert({
          message: s__(
            'AgentPlan|The questions were resolved, but the decision log could not be updated. Update the decisions from the decision log instead.',
          ),
        });
      }

      if (openQuestionsCount === 0) {
        toast(s__('AgentPlan|All questions resolved.'));
        this.$emit('resolved');
      }
    },
    async fetchPlan() {
      const query = workItemAgentPlanQuery;
      const variables = { id: this.workItemId };
      try {
        const { data } = await this.$apollo.query({ query, variables, fetchPolicy: 'no-cache' });
        return { query, variables, data };
      } catch (error) {
        Sentry.captureException(error);
        return null;
      }
    },
    async refreshQuestionThreads(noteIds) {
      const results = await Promise.allSettled(
        noteIds.map((id) =>
          this.$apollo.query({
            query: workItemNoteQuery,
            variables: { id },
            fetchPolicy: 'network-only',
          }),
        ),
      );

      const hasRefreshErrors = this.reportRejections(results);
      const threads = results
        .filter(({ status }) => status === 'fulfilled')
        .map(({ value }) => value.data?.note?.discussion)
        .filter(Boolean);

      return { threads, hasRefreshErrors };
    },
    async resolveQuestionDecisions(threads) {
      const results = await Promise.allSettled(
        threads
          .filter(({ resolved }) => resolved)
          .map(({ id, notes }) => {
            const [questionNote, ...replies] = notes.nodes;

            return resolveDuoQuestionDecisionOrThrow({
              apolloClient: this.$apollo.getClient(),
              fullPath: this.workItemFullPath,
              workItemIid: this.workItemIid,
              discussionId: id,
              questionNote,
              replies,
            });
          }),
      );

      return this.reportRejections(results);
    },
    reportRejections(results) {
      const rejected = results.filter(({ status }) => status === 'rejected');
      rejected.forEach(({ reason }) => Sentry.captureException(reason));

      return rejected.length > 0;
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown
    ref="dropdown"
    v-gl-tooltip.bottom="tooltipTitle"
    :items="items"
    :toggle-text="s__('AgentPlan|Question actions')"
    :loading="isResolving"
    icon="ellipsis_v"
    category="tertiary"
    size="small"
    text-sr-only
    no-caret
    placement="bottom-end"
    data-testid="workplan-questions-menu"
    @shown="isDropdownVisible = true"
    @hidden="isDropdownVisible = false"
  />
</template>
