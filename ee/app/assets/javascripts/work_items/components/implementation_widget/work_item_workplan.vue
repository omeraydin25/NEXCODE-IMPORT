<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { createAlert } from '~/alert';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { InternalEvents } from '~/tracking';
import { confirmAction } from '~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal';
import { __, s__, sprintf } from '~/locale';
import { clearDraft, getDraft, updateDraft } from '~/lib/utils/autosave';
import { visitUrl } from '~/lib/utils/url_utility';
import { WORKPLAN_PANEL, I18N_WORK_ITEM_ERROR_UPDATING } from '~/work_items/constants';
import {
  canCheckWorkplanCredits,
  findWorkplanWidget,
  getWorkplanFlowState,
  workplanGenerationDisabledReason,
} from 'ee/work_items/utils';
import { writeAgentPlanToCache } from 'ee/work_items/graphql/cache_utils';
import workItemAgentPlanContentQuery from 'ee/work_items/graphql/work_item_agent_plan_content.query.graphql';
import updateWorkItemAgentPlanMutation from 'ee/work_items/graphql/update_work_item_agent_plan.mutation.graphql';
import workItemGenerateWorkplanMutation from 'ee/work_items/graphql/work_item_generate_workplan.mutation.graphql';
import workItemResumeWorkplanMutation from 'ee/work_items/graphql/work_item_resume_workplan.mutation.graphql';
import workplanFlowAvailabilityQuery from 'ee/work_items/graphql/workplan_flow_availability.query.graphql';
import { workItemSoftwareFactoryQueryOptions } from 'ee/work_items/graphql/software_factory_query';
import { SOFTWARE_FACTORY_STATE_IN_FACTORY } from 'ee/work_items/constants';
import { fetchWorkplanCreditsProblem } from 'ee/work_items/graphql/workplan_credits';
import { duoChatAvailableApolloOptions } from 'ee/ai/graphql/duo_chat_available_options';
import { eventHub, REFETCH_SESSIONS, SHOW_SESSION } from 'ee/ai/events/panel';
import WorkplanInlineRow from './workplan_inline_row.vue';
import WorkplanPanel from './workplan_panel.vue';
import {
  BUILD_STATES_WITHOUT_REGENERATE,
  FLOW_ACTION_TIMEOUT_MS,
  TERMINAL_STATUS_CONFIRM_MS,
  GENERATION_STATUS_NEEDS_INPUT,
  GENERATION_STATUSES_ACTIVE,
  READINESS_SCORE_STATUS_EVALUATING,
  WORKPLAN_ACTION_EVENT,
} from './constants';
import {
  parseWorkplanUrlState,
  writeWorkplanUrl,
  clearWorkplanUrl,
} from './use_workplan_panel_state';
import { consumeWorkplanStartRequest } from './workplan_start_request';
import { buildWorkplanPageUrl, buildWorkplanQuery, trackWorkplanCreateManually } from './utils';

export default {
  name: 'WorkItemWorkplan',
  components: {
    WorkplanInlineRow,
    WorkplanPanel,
  },
  mixins: [InternalEvents.mixin()],
  inject: {
    fullPath: { default: '' },
    openDetailPanelItemPage: { default: null },
    setWorkplanCreditsProblem: { default: null },
  },
  props: {
    workItem: {
      type: Object,
      required: true,
    },
    canUpdate: {
      type: Boolean,
      required: false,
      default: false,
    },
    workItemWebUrl: {
      type: String,
      required: false,
      default: '',
    },
    isInDrawer: {
      type: Boolean,
      required: false,
      default: false,
    },
    isPanelOpen: {
      type: Boolean,
      required: false,
      default: false,
    },
    workplan: {
      type: Object,
      required: false,
      default: null,
    },
    isLoading: {
      type: Boolean,
      required: true,
    },
    canImplement: {
      type: Boolean,
      required: true,
    },
    canRunWorkplan: {
      type: Boolean,
      required: true,
    },
    build: {
      type: Object,
      required: true,
    },
    isRetryingImplementation: {
      type: Boolean,
      required: true,
    },
  },
  emits: [
    'request-panel',
    'refetch-plan',
    'run-active',
    'implementation-started',
    'retry-build',
    'retry-implementation',
    'action-pending',
  ],
  expose: ['focusContinueOnceShown'],
  data() {
    return {
      isEditing: false,
      isSaving: false,
      tmpContent: '',
      draftContent: '',
      runExpected: false,
      isStarting: false,
      terminalConfirmTimeout: null,
      isFlowActionInFlight: false,
      flowActionTimeout: null,
      hasAwaitedInput: false,
      hasTrackedView: false,
      workplanFlow: null,
      softwareFactoryState: null,
      workplanContent: null,
      isFetchingContent: false,
      isRefreshingContent: false,
      isContentStale: false,
      isContentRefreshDeferred: false,
      hasContentError: false,
      duoChatAvailable: false,
    };
  },
  apollo: {
    duoChatAvailable: {
      ...duoChatAvailableApolloOptions,
      error(error) {
        this.duoChatAvailable = false;
        Sentry.captureException(error);
      },
    },
    workplanFlow: {
      query: workplanFlowAvailabilityQuery,
      variables() {
        return { fullPath: this.workItem.namespace?.fullPath, workItemId: this.workItem.id };
      },
      update(data) {
        return getWorkplanFlowState(data);
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
    softwareFactoryState: {
      ...workItemSoftwareFactoryQueryOptions,
      skip() {
        return !this.canUpdate || !this.canRunWorkplan;
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
    workplanContent: {
      query: workItemAgentPlanContentQuery,
      variables() {
        return { id: this.workItemId };
      },
      skip() {
        return !this.shouldFetchContent;
      },
      update(data) {
        return findWorkplanWidget(data?.workItem) || null;
      },
      watchLoading(isLoading) {
        this.isFetchingContent = isLoading;
      },
      result({ loading, error, errors }) {
        if (!loading && !error && !errors?.length) {
          this.hasContentError = false;
          this.refreshStaleContent();
        }
      },
      error(error) {
        this.hasContentError = true;
        Sentry.captureException(error);
      },
      refetchWritePolicy: 'merge',
    },
  },
  computed: {
    workItemId() {
      return this.workItem.id;
    },
    workItemIid() {
      return this.workItem.iid;
    },
    workItemType() {
      return this.workItem.workItemType.name;
    },
    content() {
      return (this.hasSavedContent && this.workplanContent?.content) || '';
    },
    contentHtml() {
      return (this.hasSavedContent && this.workplanContent?.contentHtml) || '';
    },
    readinessScore() {
      return this.workplan?.readinessScore ?? null;
    },
    updatedAt() {
      return this.workplan?.updatedAt ?? null;
    },
    hasSavedContent() {
      return Boolean(this.workplan?.hasContent);
    },
    isRegenerateHidden() {
      return BUILD_STATES_WITHOUT_REGENERATE.includes(this.build.state);
    },
    // True while the state loads, so a work item in the Software Factory never offers a run.
    isInSoftwareFactory() {
      return (
        this.$apollo.queries.softwareFactoryState.loading ||
        this.softwareFactoryState === SOFTWARE_FACTORY_STATE_IN_FACTORY
      );
    },
    shouldFetchContent() {
      return this.isPanelOpen && this.hasSavedContent;
    },
    isFetchingInitialContent() {
      return this.isFetchingContent && !this.workplanContent;
    },
    isAwaitingContentRefresh() {
      return (
        this.shouldFetchContent &&
        this.isContentStale &&
        !this.hasContentError &&
        !this.isContentRefreshDeferred
      );
    },
    isLoadingContent() {
      return (
        this.isFetchingInitialContent || this.isAwaitingContentRefresh || this.isRefreshingContent
      );
    },
    generationStatus() {
      return this.workplan?.generationStatus;
    },
    openQuestionsCount() {
      return this.workplan?.openQuestionsCount;
    },
    generationDisabledReason() {
      return workplanGenerationDisabledReason(this.workplanFlow?.available ?? null);
    },
    shouldCheckWorkplanCredits() {
      return this.canUpdate && canCheckWorkplanCredits(this.workplanFlow);
    },
    isLoadingWorkplanFlow() {
      return this.$apollo.queries.workplanFlow.loading;
    },
    canStartWorkplan() {
      if (this.isLoadingWorkplanFlow) return false;
      return this.workplanFlow?.canStart ?? true;
    },
    isWorkplanStartDenied() {
      return this.workplanFlow?.canStart === false;
    },
    // While an action is in flight, EVALUATING can still come from the previous run.
    isPlanWritten() {
      return (
        this.workplan?.readinessScoreStatus === READINESS_SCORE_STATUS_EVALUATING &&
        !this.isFlowActionInFlight
      );
    },
    isFlowActive() {
      if (this.isPlanWritten) {
        return false;
      }
      return this.runExpected || GENERATION_STATUSES_ACTIVE.includes(this.generationStatus);
    },
    generation() {
      return {
        status: this.generationStatus,
        hasAwaitedInput: this.hasAwaitedInput,
        isRunning: this.isFlowActive,
        isStarting:
          this.isStarting ||
          (this.runExpected && !GENERATION_STATUSES_ACTIVE.includes(this.generationStatus)),
        latestWorkflowId: this.workplan?.latestWorkflowId ?? null,
        openQuestionsCount: this.openQuestionsCount,
        hasQuestions: Boolean(this.workplan?.questions?.nodes.length),
        questions: this.workplan?.questions?.nodes ?? [],
      };
    },
    planStorageKey() {
      return `work-plan-draft-${this.workItemId}`;
    },
    workplanViewState() {
      return {
        workItemId: this.workItemId,
        open: this.isPanelOpen,
        visible:
          this.isPanelOpen &&
          !this.isEditing &&
          !this.isLoading &&
          !this.isLoadingContent &&
          !this.hasContentError &&
          !this.isFlowActive &&
          Boolean(this.content.trim() && this.contentHtml),
      };
    },
  },
  watch: {
    isEditing(isEditing) {
      if (!isEditing) {
        this.isContentRefreshDeferred = false;
        this.refreshStaleContent();
      }
    },
    workplanViewState(state, previousState) {
      if (!state.open || state.workItemId !== previousState.workItemId) {
        this.hasTrackedView = false;
      }
      this.trackWorkplanView();
    },
    // Immediate, because the parent owns the query and the status can already be set
    // on first render rather than arriving as a change.
    generationStatus: {
      immediate: true,
      handler(status, previousStatus) {
        // The status moving is what tells us the action landed, so it, not the
        // mutation returning, is what releases the button.
        if (previousStatus !== undefined && status !== previousStatus) {
          this.setFlowActionPending(false);
          this.isStarting = false;
        }
        if (GENERATION_STATUSES_ACTIVE.includes(status)) {
          // The first read to arrive already reporting the run means it started. A first
          // `NOT_STARTED` is the expected race and keeps the placeholder.
          this.isStarting = false;
          this.cancelTerminalConfirm();
        } else if (this.runExpected) {
          this.confirmTerminalStatus();
        }
        // GENERATING covers both the refinement and plan-writing passes, so a prior
        // NEEDS_INPUT is the only signal that the next one is the second pass.
        if (status === GENERATION_STATUS_NEEDS_INPUT) {
          this.hasAwaitedInput = true;
        }
      },
    },
    isFlowActive: {
      immediate: true,
      handler(active, wasActive) {
        this.$emit('run-active', active);
        // A finished run may have replaced the plan, so the cached content is out of date.
        if (wasActive && !active) {
          // Defer refresh while editing a loaded plan so a refresh error cannot replace the editor.
          this.isContentRefreshDeferred =
            this.isEditing &&
            Boolean(this.workplanContent) &&
            !this.isLoadingContent &&
            !this.hasContentError;
          this.isContentStale = true;
          this.refreshStaleContent();
        }
      },
    },
    shouldFetchContent(shouldFetch) {
      if (shouldFetch) {
        this.refreshStaleContent();
      }
    },
    isFlowActionInFlight(pending) {
      this.$emit('action-pending', pending);
    },
    isPlanWritten(written) {
      if (!written) return;
      this.runExpected = false;
      this.cancelTerminalConfirm();
    },
  },
  created() {
    const { content: storedDraft } = this.loadFromStorage();
    if (storedDraft) {
      this.draftContent = storedDraft;
    }
    if (!this.isInDrawer) {
      window.addEventListener('popstate', this.onPopState);
      this.syncPanelFromUrl({ canClose: false });
    }
    // The Plan button enables planning, which mounts this, and leaves the run to start here.
    // The CTA already tracked the click, so this skips `onWorkplanAction`.
    if (consumeWorkplanStartRequest(this.workItemId)) {
      this.handleGenerate();
    }
  },
  mounted() {
    this.trackWorkplanView();
  },
  beforeUnmount() {
    clearTimeout(this.flowActionTimeout);
    this.cancelTerminalConfirm();
    window.removeEventListener('popstate', this.onPopState);
  },
  methods: {
    async refreshStaleContent() {
      await this.$nextTick();
      if (
        !this.isContentStale ||
        !this.shouldFetchContent ||
        this.isContentRefreshDeferred ||
        this.$apollo.queries.workplanContent.loading ||
        this.isRefreshingContent
      ) {
        return;
      }

      this.isContentStale = false;
      this.hasContentError = false;
      this.isRefreshingContent = true;
      try {
        await this.$apollo.queries.workplanContent.refetch();
      } catch {
        this.hasContentError = true;
        this.isContentStale = true;
      } finally {
        this.isRefreshingContent = false;
        if (!this.hasContentError) this.refreshStaleContent();
      }
    },
    focusContinueOnceShown() {
      this.$refs.inlineRow?.focusContinueOnceShown();
    },
    retryContent() {
      this.isContentStale = true;
      this.refreshStaleContent();
    },
    async trackWorkplanView() {
      await this.$nextTick();
      if (!this.workplanViewState.visible || this.hasTrackedView) return;

      this.hasTrackedView = true;
      this.trackEvent('view_work_item_workplan', {
        work_item_id: getIdFromGraphQLId(this.workItemId),
      });
    },
    // Tracked here rather than in the handlers, because retry and regenerate also
    // run `handleGenerate` and must still be counted apart.
    onWorkplanAction(handler, label, property) {
      this.trackEvent(WORKPLAN_ACTION_EVENT, { label, property });
      return handler();
    },
    persistField(key, value) {
      if (!key) return;
      if (value) {
        updateDraft(key, value);
      } else {
        clearDraft(key);
      }
    },
    loadFromStorage() {
      return {
        content: this.planStorageKey ? getDraft(this.planStorageKey) : null,
      };
    },
    clearStorage() {
      this.persistField(this.planStorageKey, null);
    },
    openWorkplanAt({ editing = false } = {}) {
      // The drawer can't show the workplan panel, so it opens the work item page,
      // with the intent in the URL.
      if (this.isInDrawer && this.workItemWebUrl) {
        try {
          if (this.openDetailPanelItemPage) {
            this.openDetailPanelItemPage(buildWorkplanQuery({ editing }));
          } else {
            visitUrl(buildWorkplanPageUrl(this.workItemWebUrl, { editing }));
          }
          return;
        } catch (e) {
          Sentry.captureException(e);
        }
      }
      this.isEditing = editing;
      writeWorkplanUrl({ editing });
      this.$emit('request-panel', WORKPLAN_PANEL);
    },
    openPanel() {
      if (this.isPanelOpen) {
        this.closePanel();
        return;
      }
      this.openWorkplanAt({ editing: false });
    },
    onCreateManually() {
      trackWorkplanCreateManually('inline_row');
      this.openWorkplanAt({ editing: true });
    },
    closePanel() {
      this.$emit('request-panel', null);
      clearWorkplanUrl();
      this.isEditing = false;
    },
    syncPanelFromUrl({ canClose = true } = {}) {
      const { requestsPanel, requestsEdit } = parseWorkplanUrlState();
      // The URL carries the edit intent, so mirror it whenever the panel is requested.
      if (requestsPanel) {
        this.isEditing = requestsEdit;
      }
      // URL and panel already are in sync, do nothing
      if (requestsPanel === this.isPanelOpen) {
        return;
      }
      // On initial load a missing param must not close a panel the parent opened.
      if (!requestsPanel && !canClose) {
        return;
      }
      // URL and panel are not in sync and so we open or close to match the URL.
      this.$emit('request-panel', requestsPanel ? WORKPLAN_PANEL : null);
    },
    onPopState() {
      this.syncPanelFromUrl();
    },
    handleDraftChange(value) {
      this.draftContent = value || '';
      this.persistField(this.planStorageKey, value);
    },
    showUpdateError(error) {
      createAlert({
        message: sprintf(I18N_WORK_ITEM_ERROR_UPDATING, {
          workItemType: this.workItemType,
        }),
      });
      Sentry.captureException(error);
    },
    async mutateWorkplanContent() {
      const { data } = await this.$apollo.mutate({
        mutation: updateWorkItemAgentPlanMutation,
        variables: {
          input: {
            id: this.workItemId,
            agentPlanWidget: { content: this.tmpContent },
          },
        },
        update: (cache, { data: result }) => {
          if (result?.workItemUpdate?.errors?.length === 0) {
            const updatedPlan = findWorkplanWidget(result.workItemUpdate.workItem);
            if (!updatedPlan) return;

            writeAgentPlanToCache({
              cache,
              workItemId: this.workItemId,
              workItemIid: this.workItemIid,
              content: this.tmpContent,
              contentHtml: updatedPlan.contentHtml || '',
              updatedAt: updatedPlan.updatedAt ?? null,
              aiPlanningEnabled: this.workplan?.aiPlanningEnabled ?? true,
              readinessScore: updatedPlan.readinessScore ?? null,
              readinessScoreStatus: updatedPlan.readinessScoreStatus ?? null,
              generationStatus: this.generationStatus,
              latestWorkflowId: this.workplan?.latestWorkflowId ?? null,
              openQuestionsCount: this.openQuestionsCount,
              questions: this.workplan?.questions,
            });
          }
        },
      });
      if (data.workItemUpdate.errors.length) {
        throw new Error(data.workItemUpdate.errors.join('\n'));
      }
    },
    handleStartEdit() {
      this.isEditing = true;
    },
    handleCancelEdit() {
      this.isEditing = false;
      this.draftContent = '';
      this.persistField(this.planStorageKey, null);
      // Cancelling a brand-new create (nothing saved yet) dismisses the panel so
      // no empty workplan is left behind. An existing plan returns to the view.
      if (!this.hasSavedContent) {
        this.closePanel();
      }
    },
    async handleSave(content) {
      // Defence-in-depth: the panel already trims before emitting, but
      // trimming here too means any future caller (e.g. an automated
      // save from a Duo flow) can't accidentally persist whitespace-only
      // content and flip the inline-row status pill to "Ready".
      this.tmpContent = content?.trim() || '';
      this.isSaving = true;
      try {
        await this.mutateWorkplanContent();
        this.isContentStale = false;
        this.isEditing = false;
        this.draftContent = '';
        this.persistField(this.planStorageKey, null);
      } catch (error) {
        this.showUpdateError(error);
      } finally {
        this.isSaving = false;
        this.tmpContent = '';
      }
    },
    // A terminal status is only believed once a later read still agrees, so a run that
    // momentarily reads as finished cannot end the UI's run state or stop polling.
    confirmTerminalStatus() {
      if (this.terminalConfirmTimeout) {
        return;
      }
      this.terminalConfirmTimeout = setTimeout(() => {
        this.terminalConfirmTimeout = null;
        if (GENERATION_STATUSES_ACTIVE.includes(this.generationStatus)) {
          return;
        }
        if (this.isFlowActionInFlight) {
          this.confirmTerminalStatus();
          return;
        }
        this.runExpected = false;
        this.isStarting = false;
      }, TERMINAL_STATUS_CONFIRM_MS);
    },
    cancelTerminalConfirm() {
      clearTimeout(this.terminalConfirmTimeout);
      this.terminalConfirmTimeout = null;
    },
    // Arms the watchdog alongside the flag, so the two can't drift apart and a
    // stale timer can't release an action started after it.
    setFlowActionPending(pending) {
      clearTimeout(this.flowActionTimeout);
      this.isFlowActionInFlight = pending;
      this.flowActionTimeout = pending
        ? setTimeout(() => {
            this.isFlowActionInFlight = false;
            this.isStarting = false;
          }, FLOW_ACTION_TIMEOUT_MS)
        : null;
    },
    async checkWorkplanCredits() {
      this.setFlowActionPending(true);
      const problem = await fetchWorkplanCreditsProblem(
        this.$apollo.getClient(),
        this.workplanFlow.namespaceId,
      );
      this.setFlowActionPending(false);
      return problem;
    },
    async runFlowMutation({ mutation, payloadKey, failureMessage, creditsChecked = false }) {
      if (this.generationDisabledReason || this.isFlowActionInFlight) {
        return null;
      }
      if (!creditsChecked && this.shouldCheckWorkplanCredits) {
        const creditsProblem = await this.checkWorkplanCredits();
        this.setWorkplanCreditsProblem?.(this.workItemId, creditsProblem);
        if (creditsProblem) return null;
      }

      this.runExpected = true;
      this.isStarting = true;
      this.cancelTerminalConfirm();
      this.confirmTerminalStatus();
      this.setFlowActionPending(true);
      try {
        const { data } = await this.$apollo.mutate({
          mutation,
          variables: { input: { id: this.workItemId } },
        });

        // Service messages are written for the user, so surface them verbatim.
        const { errors, workflow } = data[payloadKey];
        if (errors.length) {
          createAlert({ message: errors.join('\n') });
          this.runExpected = false;
          this.isStarting = false;
          this.setFlowActionPending(false);
          return null;
        }

        // The action deliberately stays pending here. The run keeps its old status
        // for seconds after this returns, so releasing now re-offers the same
        // action; the `generationStatus` watcher releases it instead.
        this.$emit('refetch-plan');
        eventHub.$emit(REFETCH_SESSIONS);
        if (workflow?.id) {
          eventHub.$emit(SHOW_SESSION, { id: getIdFromGraphQLId(workflow.id) });
        }
        return workflow;
      } catch (error) {
        createAlert({ message: failureMessage, captureError: true, error });
        this.runExpected = false;
        this.isStarting = false;
        this.setFlowActionPending(false);
        return null;
      }
    },
    handleGenerate({ creditsChecked = false } = {}) {
      if (this.isWorkplanStartDenied) {
        return null;
      }

      return this.runFlowMutation({
        mutation: workItemGenerateWorkplanMutation,
        payloadKey: 'workItemGenerateWorkplan',
        failureMessage: s__('AgentPlan|Something went wrong while starting workplan generation.'),
        creditsChecked,
      });
    },
    handleContinue() {
      return this.runFlowMutation({
        mutation: workItemResumeWorkplanMutation,
        payloadKey: 'workItemResumeWorkplan',
        failureMessage: s__('AgentPlan|Something went wrong while resuming workplan generation.'),
      });
    },
    handleInlineRowRegenerate() {
      return this.handleRegenerate({
        onCancel: () => this.$refs.inlineRow?.focusRegenerateToggle(),
      });
    },
    handlePanelRegenerate() {
      return this.handleRegenerate({
        onCancel: () => this.$refs.panel?.focusMoreActionsToggle(),
      });
    },
    async handleRegenerate({ onCancel } = {}) {
      if (
        this.generationDisabledReason ||
        this.isWorkplanStartDenied ||
        this.isFlowActionInFlight
      ) {
        return;
      }

      const creditsProblem = this.shouldCheckWorkplanCredits
        ? await this.checkWorkplanCredits()
        : null;
      if (creditsProblem) {
        this.closePanel();
        this.setWorkplanCreditsProblem?.(this.workItemId, creditsProblem);
        return;
      }
      this.setWorkplanCreditsProblem?.(this.workItemId, null);

      const confirmed = await confirmAction(
        s__(
          'AgentPlan|This replaces the current workplan, including any edits. This action cannot be undone.',
        ),
        {
          title: s__('AgentPlan|Regenerate workplan'),
          primaryBtnText: s__('AgentPlan|Regenerate'),
        },
      );
      if (!confirmed) {
        onCancel?.();
        return;
      }

      if (this.isEditing) {
        this.handleCancelEdit();
      }
      this.closePanel();
      this.handleGenerate({ creditsChecked: true });
    },
    async handleDelete() {
      const confirmed = await confirmAction(
        s__(
          'AgentPlan|Are you sure you want to delete this workplan? This action cannot be undone.',
        ),
        {
          primaryBtnText: __('Delete'),
          primaryBtnVariant: 'danger',
        },
      );
      if (!confirmed) return;

      this.tmpContent = '';
      this.isSaving = true;
      this.clearStorage();
      try {
        await this.mutateWorkplanContent();
      } catch (error) {
        this.showUpdateError(error);
      } finally {
        this.isSaving = false;
      }
    },
  },
};
</script>

<template>
  <div>
    <workplan-inline-row
      ref="inlineRow"
      :can-update="canUpdate"
      :is-panel-open="isPanelOpen"
      :is-loading="isLoading || isLoadingWorkplanFlow"
      :project-path="fullPath"
      :has-content="hasSavedContent"
      :work-item-id="workItemId"
      :work-item-iid="workItemIid"
      :work-item-full-path="workItem.namespace.fullPath"
      :work-item-type="workItemType"
      :work-item-web-url="workItemWebUrl"
      :readiness-score="readinessScore"
      :generation="generation"
      :generation-disabled-reason="generationDisabledReason"
      :can-implement="canImplement"
      :can-run-workplan="canRunWorkplan"
      :is-editing="isEditing"
      :build="build"
      :is-retrying-implementation="isRetryingImplementation"
      :workplan-updated-at="updatedAt"
      :can-start-workplan="canStartWorkplan"
      :is-in-software-factory="isInSoftwareFactory"
      @open="openPanel"
      @create-manually="onCreateManually"
      @generate="onWorkplanAction(handleGenerate, 'generate', 'inline_row')"
      @retry="onWorkplanAction(handleGenerate, 'retry', 'inline_row')"
      @continue="onWorkplanAction(handleContinue, 'continue', 'inline_row')"
      @regenerate="onWorkplanAction(handleInlineRowRegenerate, 'regenerate', 'inline_row')"
      @implementation-started="$emit('implementation-started')"
      @retry-build="$emit('retry-build')"
      @retry-implementation="$emit('retry-implementation')"
    />
    <workplan-panel
      ref="panel"
      :open="isPanelOpen"
      :work-item-iid="workItemIid"
      :work-item-type="workItemType"
      :work-item-web-url="workItemWebUrl"
      :readiness-score="readinessScore"
      :saved-content="content"
      :saved-content-html="contentHtml"
      :updated-at="updatedAt"
      :draft-content="draftContent"
      :can-update="canUpdate"
      :is-editing="isEditing"
      :is-saving="isSaving"
      :is-loading="isLoading || isLoadingContent || isLoadingWorkplanFlow"
      :has-content-error="hasContentError"
      :is-flow-active="isFlowActive"
      :is-action-in-flight="isFlowActionInFlight"
      :generation-disabled-reason="generationDisabledReason"
      :can-implement="canImplement"
      :can-run-workplan="canRunWorkplan"
      :can-start-workplan="canStartWorkplan"
      :is-regenerate-hidden="isRegenerateHidden"
      :is-in-software-factory="isInSoftwareFactory"
      @start-edit="handleStartEdit"
      @retry="retryContent"
      @cancel-edit="handleCancelEdit"
      @save="handleSave"
      @delete="handleDelete"
      @regenerate="onWorkplanAction(handlePanelRegenerate, 'regenerate', 'panel')"
      @generate="onWorkplanAction(handleGenerate, 'generate', 'panel')"
      @implementation-started="$emit('implementation-started')"
      @draft-change="handleDraftChange"
      @close="closePanel"
    />
  </div>
</template>
