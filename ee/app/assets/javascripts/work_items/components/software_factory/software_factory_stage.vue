<script>
import { GlCollapse, GlIcon, GlLink } from '@gitlab/ui';
import { maxBy, uniqueId } from 'lodash-es';
import { s__ } from '~/locale';
import {
  AGENT_PLATFORM_STATUS_FAILED,
  WORKFLOW_AWAITING_INPUT_STATUSES,
} from 'ee/ai/duo_agents_platform/constants';
import AgentSessionRow from 'ee/ai/shared/widgets/agent_session_row.vue';
import { STAGE_LABELS } from 'ee/ai/duo_agents_platform/pages/software_factory/constants';
import { formatAgentFlowTitle } from 'ee/ai/duo_agents_platform/utils';
import { STAGE_STATUS_ACTIVE, STAGE_STATUS_DONE } from './constants';
import { hasRunningSession } from './utils';

const CURRENT_STAGE_CLASSES = {
  running: {
    block: 'gl-bg-feedback-info',
    halo: 'gl-bg-status-info',
    dot: 'gl-bg-blue-500',
    text: 'gl-text-status-info',
    stepBorder: 'gl-border-blue-500',
  },
  stopped: {
    block: 'gl-bg-feedback-warning',
    halo: 'gl-bg-status-warning',
    dot: 'gl-bg-orange-500',
    text: 'gl-text-status-warning',
    stepBorder: 'gl-border-orange-500',
  },
  failed: {
    block: 'gl-bg-feedback-danger',
    halo: 'gl-bg-status-danger',
    dot: 'gl-bg-red-500',
    text: 'gl-text-status-danger',
    stepBorder: 'gl-border-red-500',
  },
};

const CURRENT_STAGE_STATE_TEXT = {
  running: s__('DapSoftwareFactory|Current stage'),
  stopped: s__('DapSoftwareFactory|Current stage, waiting'),
  failed: s__('DapSoftwareFactory|Current stage, session failed'),
};

export default {
  name: 'SoftwareFactoryStage',
  components: {
    AgentSessionRow,
    GlCollapse,
    GlIcon,
    GlLink,
  },
  props: {
    stage: {
      type: Object,
      required: true,
    },
    sessions: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  data() {
    return {
      isExpanded: this.stage.status === STAGE_STATUS_ACTIVE,
      contentId: uniqueId('software-factory-stage-'),
    };
  },
  computed: {
    label() {
      return STAGE_LABELS[this.stage.key];
    },
    isDone() {
      return this.stage.status === STAGE_STATUS_DONE;
    },
    isActive() {
      return this.stage.status === STAGE_STATUS_ACTIVE;
    },
    steps() {
      return this.stage.steps ?? [];
    },
    hasSessions() {
      return this.sessions.length > 0;
    },
    isStopped() {
      const workingSessions = this.sessions.filter(
        ({ status }) => !WORKFLOW_AWAITING_INPUT_STATUSES.includes(status),
      );
      return this.hasSessions && !hasRunningSession(workingSessions);
    },
    isFailed() {
      return (
        this.isStopped && maxBy(this.sessions, 'createdAt')?.status === AGENT_PLATFORM_STATUS_FAILED
      );
    },
    currentStageState() {
      if (this.isFailed) return 'failed';
      return this.isStopped ? 'stopped' : 'running';
    },
    currentStageClasses() {
      return CURRENT_STAGE_CLASSES[this.currentStageState];
    },
    stateText() {
      if (this.isDone) return s__('DapSoftwareFactory|Completed');
      if (!this.isActive) return s__('DapSoftwareFactory|Not started');
      return CURRENT_STAGE_STATE_TEXT[this.currentStageState];
    },
    agentName() {
      if (!this.isActive || !this.hasSessions) return '';

      const { title, workflowDefinition } = maxBy(this.sessions, 'createdAt');
      return formatAgentFlowTitle(title, workflowDefinition);
    },
    statusTextClass() {
      return this.isActive ? this.currentStageClasses.text : 'gl-text-subtle';
    },
    chevronIcon() {
      return this.isExpanded ? 'chevron-down' : 'chevron-right';
    },
  },
  watch: {
    isActive(isActive) {
      if (isActive) this.isExpanded = true;
    },
  },
  methods: {
    isCurrentStep(step) {
      return this.isActive && step.key === this.stage.currentStepKey;
    },
    stepBorderClass(step) {
      return this.isCurrentStep(step) ? this.currentStageClasses.stepBorder : 'gl-border-strong';
    },
    stepTextClass(step) {
      if (step.done) return 'gl-text-subtle';
      return this.isCurrentStep(step) ? 'gl-text-default' : 'gl-text-subtle';
    },
  },
};
</script>

<template>
  <li
    class="gl-border-b gl-list-none last:gl-border-b-0"
    :class="isActive && currentStageClasses.block"
    :data-testid="`stage-${stage.key}`"
  >
    <button
      type="button"
      class="gl-flex gl-w-full gl-items-center gl-gap-3 gl-border-0 gl-bg-transparent gl-px-4 gl-py-3 gl-text-left"
      :aria-expanded="String(isExpanded)"
      :aria-controls="contentId"
      data-testid="stage-toggle"
      @click="isExpanded = !isExpanded"
    >
      <gl-icon
        v-if="isDone"
        name="check-circle-filled"
        variant="subtle"
        data-testid="stage-status-done"
      />
      <span
        v-else-if="isActive"
        class="gl-flex gl-h-5 gl-w-5 gl-shrink-0 gl-items-center gl-justify-center"
      >
        <span
          class="gl-flex gl-h-6 gl-w-6 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-full"
          :class="currentStageClasses.halo"
          data-testid="stage-status-active"
        >
          <span
            class="gl-h-5 gl-w-5 gl-rounded-full"
            :class="currentStageClasses.dot"
            data-testid="stage-status-active-dot"
          ></span>
        </span>
      </span>
      <span
        v-else
        class="gl-h-5 gl-w-5 gl-shrink-0 gl-rounded-full gl-border-2 gl-border-solid gl-border-strong"
        data-testid="stage-status-pending"
      ></span>
      <span class="gl-flex gl-min-w-0 gl-grow gl-flex-wrap gl-items-baseline gl-gap-x-3">
        <span
          :class="isActive ? 'gl-font-bold gl-text-heading' : 'gl-text-subtle'"
          data-testid="stage-label"
        >
          {{ label }}
        </span>
        <span v-if="agentName" class="gl-text-sm gl-text-subtle" data-testid="stage-agent-name">
          {{ agentName }}
        </span>
      </span>
      <span class="gl-sr-only" data-testid="stage-state-text">{{ stateText }}</span>
      <span
        v-if="stage.statusText"
        class="gl-shrink-0 gl-whitespace-nowrap gl-text-sm"
        :class="statusTextClass"
        data-testid="stage-status-text"
      >
        {{ stage.statusText }}
      </span>
      <gl-icon :name="chevronIcon" :size="12" variant="subtle" />
    </button>

    <gl-collapse :id="contentId" :visible="isExpanded">
      <div class="gl-ml-6 gl-flex gl-flex-col gl-gap-4 gl-px-4 gl-pb-4">
        <ul
          v-if="steps.length"
          class="gl-m-0 gl-flex gl-flex-col gl-gap-3 gl-p-0"
          data-testid="stage-steps"
        >
          <li
            v-for="step in steps"
            :key="step.key"
            class="gl-flex gl-list-none gl-items-center gl-gap-3 gl-text-sm"
            data-testid="stage-step"
          >
            <span
              v-if="step.done"
              class="gl-flex gl-h-4 gl-w-4 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-sm gl-border-1 gl-border-solid gl-border-feedback-success"
              data-testid="stage-step-done"
            >
              <gl-icon name="check-sm" :size="12" variant="success" />
              <span class="gl-sr-only" data-testid="stage-step-done-text">{{
                s__('DapSoftwareFactory|Completed')
              }}</span>
            </span>
            <span
              v-else
              class="gl-h-4 gl-w-4 gl-shrink-0 gl-rounded-sm gl-border-1 gl-border-solid"
              :class="stepBorderClass(step)"
              data-testid="stage-step-pending"
            ></span>
            <span :class="stepTextClass(step)">
              <span :class="{ 'gl-line-through': step.done }" data-testid="stage-step-text">{{
                step.text
              }}</span>
              <gl-link
                v-for="mergeRequest in step.mergeRequests"
                :key="mergeRequest.id"
                :href="mergeRequest.webPath"
                class="gl-ml-1"
                data-testid="stage-step-merge-request-link"
              >
                {{ mergeRequest.reference }}
              </gl-link>
            </span>
          </li>
        </ul>
        <section v-if="hasSessions" data-testid="stage-sessions">
          <h4 class="gl-mb-2 gl-mt-0 gl-text-sm gl-font-semibold gl-text-subtle">
            {{ s__('DapSoftwareFactory|Sessions') }}
          </h4>
          <div class="gl-flex gl-flex-col gl-rounded-base gl-bg-subtle">
            <agent-session-row v-for="session in sessions" :key="session.id" :session="session" />
          </div>
        </section>
      </div>
    </gl-collapse>
  </li>
</template>
