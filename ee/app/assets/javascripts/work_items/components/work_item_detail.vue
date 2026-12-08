<script>
import WorkItemDetail from '~/work_items/components/work_item_detail.vue';
import ImplementationWidget from 'ee/work_items/components/implementation_widget/implementation_widget.vue';
import WorkplanStickyHeaderQuestions from 'ee/work_items/components/implementation_widget/workplan_sticky_header_questions.vue';
import WorkItemDecisionLog from 'ee/work_items/components/decision_log/work_item_decision_log.vue';
import WorkItemAgentSessions from 'ee/work_items/components/agent_sessions/index.vue';
import WorkItemPlanCta from 'ee/work_items/components/work_item_plan_cta.vue';
import WorkItemSendToSoftwareFactory from 'ee/work_items/components/work_item_send_to_software_factory.vue';
import WorkItemSoftwareFactory from 'ee/work_items/components/software_factory/work_item_software_factory.vue';
import WorkplanCreditsAlert from 'ee/work_items/components/workplan_credits_alert.vue';
import { WORKPLAN_PANEL, DECISION_LOG_PANEL, STATE_CLOSED } from '~/work_items/constants';
import { findAiSessionWidget } from '~/work_items/utils';
import { findDecisionLogWidget, findWorkplanWidget, isWorkplanEnabled } from 'ee/work_items/utils';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';

export default {
  name: 'WorkItemDetailEE',
  WORKPLAN_PANEL,
  DECISION_LOG_PANEL,
  STATE_CLOSED,
  components: {
    WorkItemDetail,
    ImplementationWidget,
    WorkItemAgentSessions,
    WorkItemDecisionLog,
    WorkItemPlanCta,
    WorkItemSendToSoftwareFactory,
    WorkItemSoftwareFactory,
    WorkplanCreditsAlert,
    WorkplanStickyHeaderQuestions,
  },
  mixins: [glFeatureFlagsMixin(), glListenersMixin],
  provide() {
    return {
      setWorkplanCreditsProblem: this.setWorkplanCreditsProblem,
    };
  },
  inheritAttrs: false,
  data() {
    return {
      workplanCredits: { workItemId: null, problem: null },
    };
  },
  methods: {
    async setWorkplanCreditsProblem(workItemId, problem) {
      this.workplanCredits = { workItemId, problem };
      if (!problem) return;

      await this.$nextTick();
      this.$refs.workplanCreditsAlert?.focus();
    },
    workplanCreditsProblemFor(workItem) {
      return this.workplanCredits.workItemId === workItem.id ? this.workplanCredits.problem : null;
    },
    showAgentSessions(workItem) {
      const widget = findAiSessionWidget(workItem);
      return Boolean(widget) && widget.canReadDuoWorkflows !== false;
    },
    isWorkplanAvailable(workItem) {
      return isWorkplanEnabled(workItem);
    },
    showImplementationWidget({ workItem, editMode, canUpdate }) {
      if (!this.isWorkplanAvailable(workItem) || editMode) return false;

      return !(
        workItem.state === STATE_CLOSED &&
        canUpdate &&
        !findWorkplanWidget(workItem).hasContent
      );
    },
    showWorkplanCreditsAlert({ workItem, editMode, canUpdate }) {
      if (!this.workplanCreditsProblemFor(workItem) || workItem.state === STATE_CLOSED)
        return false;

      return (
        this.showImplementationWidget({ workItem, editMode, canUpdate }) ||
        this.showPlanCta({
          workItem,
          editMode,
          canUpdate,
          agentPlanWidget: findWorkplanWidget(workItem),
        })
      );
    },
    showDecisionLog(workItem) {
      return Boolean(this.glFeatures?.decisionLog) && Boolean(findDecisionLogWidget(workItem));
    },
    showSoftwareFactory(workItem, isDetailPanel) {
      return (
        Boolean(this.glFeatures?.dapSoftwareFactory) &&
        Boolean(this.glFeatures?.dapSoftwareFactorySidePanel) &&
        Boolean(workItem.project) &&
        !isDetailPanel &&
        isWorkplanEnabled(workItem)
      );
    },
    // Nothing pushes the open questions count, so answering a question refetches it here,
    // where both the discussion and the Workplan widget are rendered.
    refetchWorkplan() {
      this.$refs.implementationWidget?.refetchWorkplan();
    },
    onStickyHeaderQuestionsResolved() {
      this.$refs.implementationWidget?.focusWorkplanContinueOnceShown();
    },
    // Flows can only run in a project, so planning actions aren't offered on group-level work items.
    canOfferPlanningActions({ workItem, editMode, canUpdate, agentPlanWidget }) {
      return (
        Boolean(workItem.project) &&
        workItem.state !== STATE_CLOSED &&
        !editMode &&
        canUpdate &&
        Boolean(agentPlanWidget)
      );
    },
    showPlanCta(slotProps) {
      return (
        this.canOfferPlanningActions(slotProps) && !slotProps.agentPlanWidget.aiPlanningEnabled
      );
    },
  },
};
</script>

<template>
  <work-item-detail v-bind="$attrs" v-on="glListeners()" @duo-question-answered="refetchWorkplan">
    <template
      #widgets-top="{ workItem, canUpdate, isDetailPanel, activePanel, editMode, requestPanel }"
    >
      <workplan-credits-alert
        v-if="showWorkplanCreditsAlert({ workItem, editMode, canUpdate })"
        ref="workplanCreditsAlert"
        :problem="workplanCreditsProblemFor(workItem)"
        class="gl-mb-5"
      />
      <!-- eslint-disable local-rules/vue-no-web-url -- Internal drawer-redirect URL; webUrl is what the work-item fragment already exposes. -->
      <implementation-widget
        v-if="showImplementationWidget({ workItem, editMode, canUpdate })"
        ref="implementationWidget"
        :work-item="workItem"
        :work-item-web-url="workItem.webUrl"
        :is-in-drawer="isDetailPanel"
        :is-panel-open="activePanel === $options.WORKPLAN_PANEL"
        :can-update="canUpdate"
        class="gl-mb-5"
        @request-panel="requestPanel"
      />
      <!-- eslint-enable local-rules/vue-no-web-url -->
    </template>
    <template #sticky-header-append="{ workItem }">
      <workplan-sticky-header-questions
        v-if="workItem && isWorkplanAvailable(workItem)"
        :work-item-id="workItem.id"
        :work-item-iid="workItem.iid"
        :work-item-full-path="workItem.namespace.fullPath"
        :can-update="Boolean(workItem.userPermissions?.updateWorkItem)"
        :can-run-workplan="workItem.state !== $options.STATE_CLOSED"
        @questions-resolved="onStickyHeaderQuestionsResolved"
      />
    </template>
    <template #header-actions="{ workItem, isDetailPanel, activePanel, requestPanel }">
      <!-- eslint-disable local-rules/vue-no-web-url -- Internal drawer-redirect URL; webUrl is what the work-item fragment already exposes. -->
      <work-item-decision-log
        v-if="showDecisionLog(workItem)"
        :work-item="workItem"
        :work-item-web-url="workItem.webUrl"
        :has-panel-portal="!isDetailPanel"
        :is-panel-open="activePanel === $options.DECISION_LOG_PANEL"
        @request-panel="requestPanel"
      />
      <!-- eslint-enable local-rules/vue-no-web-url -->
      <work-item-software-factory
        v-if="showSoftwareFactory(workItem, isDetailPanel)"
        :work-item="workItem"
        :active-panel="activePanel"
        @request-panel="requestPanel"
      />
    </template>
    <template
      #plan-cta="{ workItem, canUpdate, editMode, agentPlanWidget, isDetailPanel, onError }"
    >
      <work-item-plan-cta
        v-if="showPlanCta({ workItem, editMode, canUpdate, agentPlanWidget })"
        :work-item="workItem"
        :is-in-drawer="isDetailPanel"
        @error="onError($event)"
      />
      <!-- Plan turns on AI planning too, so Send stays after Plan hides. -->
      <work-item-send-to-software-factory
        v-if="canOfferPlanningActions({ workItem, editMode, canUpdate, agentPlanWidget })"
        :work-item-id="workItem.id"
        @error="onError($event)"
      />
    </template>
    <template #widgets="{ workItem }">
      <work-item-agent-sessions v-if="showAgentSessions(workItem)" :work-item-id="workItem.id" />
    </template>
  </work-item-detail>
</template>
