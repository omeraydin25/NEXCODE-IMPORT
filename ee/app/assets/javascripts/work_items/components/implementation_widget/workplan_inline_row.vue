<script>
import {
  GlButton,
  GlButtonGroup,
  GlDisclosureDropdown,
  GlDisclosureDropdownGroup,
  GlDisclosureDropdownItem,
  GlIcon,
  GlLink,
  GlLoadingIcon,
  GlSprintf,
} from '@gitlab/ui';
import { s__ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { helpPagePath } from '~/helpers/help_page_helper';
import HelpPopover from '~/vue_shared/components/help_popover.vue';
import DuoWorkItemToMrAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_action.vue';
import DuoWorkItemToMrUpdateAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_update_action.vue';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import ImplementationWidgetSegment from 'ee/vue_shared/components/work_items/implementation_widget_segment.vue';
import {
  WORKPLAN_GOAL_PREFIX,
  WORKPLAN_SOURCE,
  GENERATE_MR_BUTTON_OPTIONS,
  IMPLEMENTATION_UNAVAILABLE_MESSAGE,
  IMPLEMENTATION_HELP_PATH,
  GENERATION_STATUS_GENERATING,
  GENERATION_STATUS_NEEDS_INPUT,
  GENERATION_STATUS_CANCELED,
  GENERATION_STATUS_FAILED,
  GENERATION_STATUSES,
  WORKPLAN_ACTION,
  BUILD_STATE,
  BUILD_STATE_VARIANTS,
  BUILD_STATE_LABELS,
  BUILD_STATES_ENDED_EARLY,
  BUILD_STATES_WITH_OPEN_MERGE_REQUESTS,
  BUILD_STATES_WITHOUT_IMPLEMENTATION,
  BUILD_STATES_WITHOUT_REGENERATE,
} from './constants';
import {
  canResolveOpenQuestions,
  getAwaitingInputLabel,
  isValidReadinessScore,
  isWorkplanChangedSinceBuild,
  trackWorkplanImplement,
  trackWorkplanUpdateImplementation,
} from './utils';
import WorkplanQuestionNavigator from './workplan_question_navigator.vue';
import WorkplanQuestionsMenu from './workplan_questions_menu.vue';
import WorkplanStatusBar from './workplan_status_bar.vue';
import WorkplanAvailabilityPopover from './workplan_availability_popover.vue';
import WorkplanBuildSegment from './workplan_build_segment.vue';

export default {
  name: 'WorkplanInlineRow',
  components: {
    ImplementationWidgetSegment,
    GlButton,
    GlButtonGroup,
    GlIcon,
    GlLink,
    GlLoadingIcon,
    GlSprintf,
    HelpPopover,
    GlDisclosureDropdown,
    GlDisclosureDropdownGroup,
    GlDisclosureDropdownItem,
    DuoWorkItemToMrAction,
    DuoWorkItemToMrUpdateAction,
    WorkplanQuestionNavigator,
    WorkplanQuestionsMenu,
    WorkplanStatusBar,
    WorkplanAvailabilityPopover,
    ViewSessionButton,
    WorkplanBuildSegment,
  },
  props: {
    generationDisabledReason: {
      type: String,
      required: false,
      default: '',
    },
    hasContent: {
      type: Boolean,
      required: false,
      default: false,
    },
    canUpdate: {
      type: Boolean,
      required: false,
      default: false,
    },
    isPanelOpen: {
      type: Boolean,
      required: false,
      default: false,
    },
    isLoading: {
      type: Boolean,
      required: true,
    },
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
    workItemType: {
      type: String,
      required: false,
      default: null,
    },
    workItemWebUrl: {
      type: String,
      required: false,
      default: '',
    },
    readinessScore: {
      type: Number,
      required: false,
      default: null,

      validator: isValidReadinessScore,
    },
    projectPath: {
      type: String,
      required: false,
      default: '',
    },
    generation: {
      type: Object,
      required: false,
      default: () => ({}),
      validator: ({ status }) => status == null || GENERATION_STATUSES.includes(status),
    },
    canImplement: {
      type: Boolean,
      required: true,
    },
    canRunWorkplan: {
      type: Boolean,
      required: true,
    },
    isEditing: {
      type: Boolean,
      required: true,
    },
    build: {
      type: Object,
      required: true,
      validator: ({ state }) => Object.values(BUILD_STATE).includes(state),
    },
    isRetryingImplementation: {
      type: Boolean,
      required: true,
    },
    workplanUpdatedAt: {
      type: String,
      required: false,
      default: null,
    },
    canStartWorkplan: {
      type: Boolean,
      required: true,
    },
    // The Software Factory writes the workplan of its work items.
    isInSoftwareFactory: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: [
    'open',
    'create-manually',
    'generate',
    'retry',
    'continue',
    'regenerate',
    'implementation-started',
    'retry-build',
    'retry-implementation',
  ],
  expose: ['focusContinueOnceShown', 'focusRegenerateToggle'],
  data() {
    return {
      shouldFocusContinue: false,
      isUpdateImplementationRendered: false,
    };
  },
  computed: {
    helpPopoverOptions() {
      return {
        title: s__('AgentPlan|What is a workplan?'),
      };
    },
    isAwaitingInput() {
      return this.generation.status === GENERATION_STATUS_NEEDS_INPUT;
    },
    hasFailedGeneration() {
      return this.generation.status === GENERATION_STATUS_FAILED;
    },
    isFlowActive() {
      return this.generation.isRunning;
    },
    isStarting() {
      return Boolean(this.generation.isStarting);
    },
    isAwaitingContinuePermission() {
      return (
        this.isAwaitingInput &&
        !this.isStarting &&
        this.isLoading &&
        this.canUpdate &&
        this.canRunWorkplan
      );
    },
    showAwaitingInputIcon() {
      return this.isAwaitingInput && !this.isStarting && !this.isAwaitingContinuePermission;
    },
    showContinueHint() {
      return (
        this.isAwaitingInput &&
        !this.isStarting &&
        !this.isLoading &&
        this.canUpdate &&
        this.canRunWorkplan &&
        !this.canStartWorkplan
      );
    },
    showQuestionNavigator() {
      return (
        this.isAwaitingInput &&
        !this.isStarting &&
        !this.isAwaitingContinuePermission &&
        this.generation.openQuestionsCount > 0
      );
    },
    showQuestionsMenu() {
      return (
        this.showQuestionNavigator &&
        this.canUpdate &&
        this.canRunWorkplan &&
        canResolveOpenQuestions(this.generation.questions)
      );
    },
    awaitingInputLabel() {
      const { openQuestionsCount, hasQuestions } = this.generation;

      if (!openQuestionsCount) {
        // A count of `0` also covers a run that paused without asking anything, such as on a
        // tool approval, so only claim every question is answered when some were asked.
        return hasQuestions
          ? s__('AgentPlan|All questions resolved')
          : s__('AgentPlan|Awaiting input');
      }

      return getAwaitingInputLabel(openQuestionsCount);
    },
    notStartedStatus() {
      if (this.isLoading && this.canUpdate) {
        return { label: '', variant: 'placeholder', isLoading: true };
      }
      return {
        label:
          this.canUpdate && this.canStartWorkplan
            ? s__('AgentPlan|Not yet created')
            : s__('AgentPlan|No workplan'),
        variant: 'placeholder',
      };
    },
    statusByGenerationStatus() {
      return {
        [GENERATION_STATUS_GENERATING]: {
          // A saved plan means the run is past its review pass, same as a resumed run,
          // so only a run with neither reports that it is still reviewing.
          label:
            this.generation.hasAwaitedInput || this.hasContent
              ? s__('AgentPlan|Generating workplan...')
              : s__('AgentPlan|Reviewing work item...'),
          variant: 'duo',
        },
        [GENERATION_STATUS_NEEDS_INPUT]: {
          label: this.awaitingInputLabel,
          variant: 'warning',
        },
        // Canceled runs aren't errors, but still offer the default actions rather than retry.
        [GENERATION_STATUS_CANCELED]: {
          label: s__('AgentPlan|Generation canceled'),
          variant: 'neutral',
        },
        [GENERATION_STATUS_FAILED]: {
          label: s__('AgentPlan|Generation failed'),
          variant: 'error',
        },
      };
    },
    hasImplementation() {
      return !BUILD_STATES_WITHOUT_IMPLEMENTATION.includes(this.build.state);
    },
    implementationLabel() {
      return BUILD_STATE_LABELS[this.build.state] ?? s__('AgentPlan|Implementation in progress');
    },
    implementationStatus() {
      if (this.isFlowActive) {
        return this.isAwaitingInput && !this.isStarting
          ? { label: this.awaitingInputLabel, variant: 'warning' }
          : { label: s__('AgentPlan|Regenerating...'), variant: 'duo' };
      }

      return {
        label: this.implementationLabel,
        variant: BUILD_STATE_VARIANTS[this.build.state],
      };
    },
    showBuildSegment() {
      return (
        Boolean(this.build.hasError) ||
        (this.hasImplementation && !BUILD_STATES_ENDED_EARLY.includes(this.build.state))
      );
    },
    statusSessionId() {
      if (this.hasImplementation && !this.isFlowActive) {
        return this.build.state === BUILD_STATE.FAILED ? this.build.sessionId : null;
      }
      return this.showSessionButton ? this.sessionId : null;
    },
    status() {
      if (this.isAwaitingContinuePermission) {
        return { label: '', variant: 'placeholder', isLoading: true };
      }
      if (this.hasImplementation) {
        return this.implementationStatus;
      }
      // An active run wins over content: on a regenerate the previous plan is still
      // saved, so its presence must not mask the run in progress.
      if (this.isStarting) {
        return { label: s__('AgentPlan|Preparing...'), variant: 'duo' };
      }
      if (this.isFlowActive) {
        return this.statusByGenerationStatus[this.generation.status];
      }
      if (this.hasContent) {
        return { label: s__('AgentPlan|Ready for review'), variant: 'success' };
      }
      return this.statusByGenerationStatus[this.generation.status] ?? this.notStartedStatus;
    },
    showRetryImplementationAction() {
      return (
        Boolean(this.build.canRestart) &&
        !this.isFlowActive &&
        this.build.state === BUILD_STATE.FAILED
      );
    },
    showImplementationMenu() {
      return (
        this.canUpdate &&
        this.canRunWorkplan &&
        !this.isFlowActive &&
        !this.isRetryingImplementation &&
        BUILD_STATES_WITH_OPEN_MERGE_REQUESTS.includes(this.build.state) &&
        this.hasWorkplanChanged
      );
    },
    hasWorkplanChanged() {
      return isWorkplanChangedSinceBuild({
        workplanUpdatedAt: this.workplanUpdatedAt,
        build: this.build,
      });
    },
    showRegenerateDropdown() {
      return (
        this.canUpdate &&
        this.canRunWorkplan &&
        this.canStartWorkplan &&
        !this.isInSoftwareFactory &&
        !this.isEditing &&
        !BUILD_STATES_WITHOUT_REGENERATE.includes(this.build.state)
      );
    },
    regenerateItem() {
      const isUnavailable = Boolean(this.generationDisabledReason);

      return {
        text: s__('AgentPlan|Regenerate'),
        icon: 'tanuki-ai',
        extraAttrs: {
          'aria-disabled': isUnavailable,
          class: isUnavailable ? '!gl-text-disabled' : '',
        },
        action: () => {
          if (!isUnavailable) this.$emit('regenerate');
        },
      };
    },
    showWorkplanToggle() {
      return this.hasContent && !this.isFlowActive;
    },
    canStartNewWorkplan() {
      return (
        this.canUpdate && this.canStartWorkplan && !this.isInSoftwareFactory && !this.hasContent
      );
    },
    helpPopoverMessage() {
      return this.canStartNewWorkplan
        ? s__(
            'AgentPlan|A workplan breaks a work item into clear, ordered steps that guide implementation. Create one manually, or generate it with GitLab Duo. %{linkStart}Learn more%{linkEnd}.',
          )
        : s__(
            'AgentPlan|A workplan breaks a work item into clear, ordered steps that guide implementation. %{linkStart}Learn more%{linkEnd}.',
          );
    },
    showCreateWorkplanAction() {
      return (
        this.canStartNewWorkplan &&
        !this.isLoading &&
        !this.isFlowActive &&
        !this.hasFailedGeneration
      );
    },
    showRetryAction() {
      return this.canStartNewWorkplan && this.hasFailedGeneration && !this.isStarting;
    },
    showContinueAction() {
      return (
        this.isAwaitingInput &&
        this.canUpdate &&
        this.canRunWorkplan &&
        this.canStartWorkplan &&
        !this.isStarting &&
        !this.showQuestionsMenu
      );
    },
    isRetryAction() {
      return this.primaryAction === WORKPLAN_ACTION.RETRY;
    },
    primaryAction() {
      if (this.showContinueAction) return WORKPLAN_ACTION.CONTINUE;
      if (this.showWorkplanToggle) return WORKPLAN_ACTION.VIEW;
      if (this.showRetryAction) return WORKPLAN_ACTION.RETRY;
      if (this.showCreateWorkplanAction) return WORKPLAN_ACTION.CREATE;
      return WORKPLAN_ACTION.NONE;
    },
    showAvailabilityPopover() {
      return (
        Boolean(this.generationDisabledReason) &&
        [WORKPLAN_ACTION.CREATE, WORKPLAN_ACTION.CONTINUE, WORKPLAN_ACTION.RETRY].includes(
          this.primaryAction,
        )
      );
    },
    sessionId() {
      return this.generation.latestWorkflowId
        ? getIdFromGraphQLId(this.generation.latestWorkflowId)
        : null;
    },
    isGenerating() {
      return this.isFlowActive && this.generation.status === GENERATION_STATUS_GENERATING;
    },
    isFailedWithoutPlan() {
      return !this.isFlowActive && !this.hasContent && this.hasFailedGeneration;
    },
    showSessionButton() {
      if (!this.sessionId || this.isStarting) return false;

      return this.isGenerating || this.isFailedWithoutPlan;
    },
    showGenerateMrAction() {
      return this.hasContent && this.canUpdate && !this.isFlowActive && this.canImplement;
    },
  },
  watch: {
    async generation(generation, previous) {
      const isStartedByUser =
        generation.isStarting && !previous.isStarting && generation.status === previous.status;
      if (!isStartedByUser) {
        return;
      }
      await this.$nextTick();
      if (document.activeElement === document.body) {
        this.$refs.status.focus();
      }
    },
    async showQuestionsMenu(isShown) {
      if (isShown || !this.shouldFocusContinue) return;

      this.shouldFocusContinue = false;
      await this.$nextTick();
      if (this.showContinueAction) {
        this.$refs.generationButton?.$el.focus();
      } else {
        this.$refs.status.focus();
      }
    },
  },
  methods: {
    trackImplement() {
      trackWorkplanImplement('inline_row', this.readinessScore);
    },
    trackUpdateImplementation() {
      trackWorkplanUpdateImplementation('inline_row', this.readinessScore);
    },
    focusContinueOnceShown() {
      this.shouldFocusContinue = true;
    },
    focusRegenerateToggle() {
      this.$refs.regenerateDropdown?.focusToggle();
    },
  },
  createWorkplanDropdownItems: [
    {
      text: s__('AgentPlan|Create manually'),
      extraAttrs: {
        'data-testid': 'create-workplan-dropdown-item',
      },
    },
  ],
  WORKPLAN_GOAL_PREFIX,
  WORKPLAN_SOURCE,
  generateMrButtonOptions: GENERATE_MR_BUTTON_OPTIONS,
  IMPLEMENTATION_UNAVAILABLE_MESSAGE,
  IMPLEMENTATION_HELP_PATH,
  workplanHelpPath: helpPagePath('user/work_items/workplan'),
  WORKPLAN_ACTION,
};
</script>

<template>
  <div
    data-testid="workplan-inline-row"
    class="gl-relative gl-flex gl-w-fit gl-flex-wrap gl-items-stretch gl-justify-between gl-gap-x-6 gl-gap-y-4 gl-rounded-2xl"
  >
    <div class="gl-flex gl-gap-4">
      <div class="gl-isolate gl-flex">
        <workplan-status-bar :variant="status.variant" />
      </div>
      <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-x-4 gl-gap-y-3">
        <implementation-widget-segment :label="s__('AgentPlan|Workplan')">
          <template #label-append>
            <help-popover
              v-if="!hasContent && !isFlowActive"
              :options="helpPopoverOptions"
              class="gl-inline-flex"
            >
              <gl-sprintf :message="helpPopoverMessage">
                <template #link="{ content }">
                  <gl-link :href="$options.workplanHelpPath" target="_blank">{{ content }}</gl-link>
                </template>
              </gl-sprintf>
            </help-popover>
          </template>
          <span
            ref="status"
            tabindex="-1"
            class="gl-inline-flex gl-items-center gl-gap-2 gl-text-subtle"
            data-testid="workplan-status"
          >
            <gl-icon
              v-if="showAwaitingInputIcon"
              name="status"
              :size="14"
              variant="warning"
              data-testid="awaiting-input-icon"
            />
            <gl-loading-icon
              v-if="status.isLoading"
              size="sm"
              inline
              :label="s__('AgentPlan|Loading workplan')"
              data-testid="workplan-status-loading"
            />
            {{ status.label }}
            <view-session-button
              v-if="statusSessionId"
              :session-id="statusSessionId"
              size="small"
              icon-only
              toggle
              class="-gl-my-2"
              data-testid="view-workplan-session-button"
            />
          </span>
          <span v-if="showContinueHint" class="gl-text-subtle" data-testid="workplan-continue-hint">
            {{
              s__(
                "AgentPlan|You don't have permission to continue this run. Someone who can start GitLab Duo flows can continue it.",
              )
            }}
          </span>
        </implementation-widget-segment>
        <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
          <workplan-question-navigator
            v-if="showQuestionNavigator"
            :questions="generation.questions"
            surface="inline_row"
          />
          <workplan-questions-menu
            v-if="showQuestionsMenu"
            :work-item-id="workItemId"
            :work-item-iid="workItemIid"
            :work-item-full-path="workItemFullPath"
            :questions="generation.questions"
            @resolved="focusContinueOnceShown"
          />
          <gl-button-group v-if="primaryAction === $options.WORKPLAN_ACTION.VIEW">
            <gl-button
              :aria-pressed="String(isPanelOpen)"
              category="secondary"
              data-testid="open-workplan-button"
              @click="$emit('open')"
            >
              {{ __('View') }}
            </gl-button>
            <gl-disclosure-dropdown
              v-if="showRegenerateDropdown"
              ref="regenerateDropdown"
              :toggle-text="s__('AgentPlan|More workplan actions')"
              :auto-close="!generationDisabledReason"
              text-sr-only
              placement="bottom-end"
              positioning-strategy="fixed"
              data-testid="view-workplan-dropdown"
            >
              <gl-disclosure-dropdown-item
                ref="regenerateItem"
                :item="regenerateItem"
                data-testid="regenerate-workplan-dropdown-item"
              />
              <template v-if="generationDisabledReason" #footer>
                <workplan-availability-popover
                  :target="() => $refs.regenerateItem?.$el"
                  :reason="generationDisabledReason"
                  placement="left"
                />
              </template>
            </gl-disclosure-dropdown>
          </gl-button-group>
          <gl-button
            v-else-if="primaryAction === $options.WORKPLAN_ACTION.CONTINUE"
            ref="generationButton"
            :disabled="Boolean(generationDisabledReason)"
            accessible-disabled
            icon="tanuki-ai"
            data-testid="continue-workplan-button"
            @click="$emit('continue')"
          >
            {{ s__('AgentPlan|Continue') }}
          </gl-button>
          <gl-button-group
            v-else-if="
              primaryAction === $options.WORKPLAN_ACTION.RETRY ||
              primaryAction === $options.WORKPLAN_ACTION.CREATE
            "
          >
            <gl-button
              ref="generationButton"
              :disabled="Boolean(generationDisabledReason)"
              accessible-disabled
              icon="tanuki-ai"
              :data-testid="isRetryAction ? 'retry-workplan-button' : 'inline-generate-button'"
              @click="$emit(isRetryAction ? 'retry' : 'generate')"
            >
              {{ isRetryAction ? s__('AgentPlan|Try again') : s__('AgentPlan|Generate') }}
            </gl-button>
            <gl-disclosure-dropdown
              :items="$options.createWorkplanDropdownItems"
              :toggle-text="s__('AgentPlan|More options')"
              text-sr-only
              placement="bottom-end"
              data-testid="create-workplan-dropdown"
              @action="$emit('create-manually')"
            />
          </gl-button-group>
          <workplan-availability-popover
            v-if="showAvailabilityPopover"
            :target="() => $refs.generationButton?.$el"
            :reason="generationDisabledReason"
          />
          <duo-work-item-to-mr-action
            v-if="showGenerateMrAction"
            :project-path="projectPath"
            :work-item-iid="workItemIid"
            :work-item-type="workItemType"
            :work-item-web-url="workItemWebUrl"
            :additional-goal-context="$options.WORKPLAN_GOAL_PREFIX"
            :source="$options.WORKPLAN_SOURCE"
            :generate-mr-button-options="$options.generateMrButtonOptions"
            :disabled-flow-message="$options.IMPLEMENTATION_UNAVAILABLE_MESSAGE"
            :disabled-flow-help-path="$options.IMPLEMENTATION_HELP_PATH"
            data-testid="generate-mr-with-duo"
            @triggering="trackImplement"
            @agent-flow-started="$emit('implementation-started')"
          />
          <gl-button
            v-if="showRetryImplementationAction"
            icon="tanuki-ai"
            :loading="isRetryingImplementation"
            data-testid="retry-implementation-button"
            @click="$emit('retry-implementation')"
          >
            {{ s__('AgentPlan|Try again') }}
          </gl-button>
        </div>
        <workplan-build-segment
          v-if="showBuildSegment"
          class="md:gl-ml-6"
          :state="build.state"
          :merge-requests="build.mergeRequests"
          :session-id="build.sessionId"
          :has-error="Boolean(build.hasError)"
          @retry="$emit('retry-build')"
        />
        <gl-disclosure-dropdown
          v-if="showImplementationMenu"
          :class="{ 'gl-hidden': !isUpdateImplementationRendered }"
          icon="ellipsis_v"
          category="tertiary"
          no-caret
          text-sr-only
          :toggle-text="s__('AgentPlan|More implementation actions')"
          placement="bottom-end"
          positioning-strategy="fixed"
          data-testid="implementation-actions-dropdown"
        >
          <gl-disclosure-dropdown-group>
            <duo-work-item-to-mr-update-action
              :project-path="projectPath"
              :work-item-iid="workItemIid"
              :work-item-web-url="workItemWebUrl"
              :merge-requests="build.mergeRequests"
              :disabled-flow-message="$options.IMPLEMENTATION_UNAVAILABLE_MESSAGE"
              :disabled-flow-help-path="$options.IMPLEMENTATION_HELP_PATH"
              data-testid="update-implementation-item"
              @triggering="trackUpdateImplementation"
              @render-mode-change="isUpdateImplementationRendered = $event"
              @agent-flow-started="$emit('implementation-started')"
            />
          </gl-disclosure-dropdown-group>
        </gl-disclosure-dropdown>
      </div>
    </div>
  </div>
</template>
