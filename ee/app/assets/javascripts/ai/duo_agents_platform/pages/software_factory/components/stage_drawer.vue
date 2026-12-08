<script>
import {
  GlAlert,
  GlButton,
  GlCollapsibleListbox,
  GlDrawer,
  GlFormCheckbox,
  GlFormGroup,
  GlFormRadioGroup,
  GlLink,
  GlToggle,
} from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__, sprintf } from '~/locale';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import { getContentWrapperHeight } from '~/lib/utils/dom_utils';
import { findDefaultFlowId } from '../factory_configuration_yaml';
import {
  MODE_AUTOMATED,
  MODE_MANUAL,
  STAGE_DEFAULT_SETTINGS,
  STAGE_LABELS,
  STAGE_REVIEW,
} from '../constants';
import {
  messagesUnder,
  messageTextFor,
  stageMessagePath,
  statusMessagePath,
} from '../validation_messages';

export default {
  name: 'StageDrawer',
  components: {
    GlAlert,
    GlButton,
    GlCollapsibleListbox,
    GlDrawer,
    GlFormCheckbox,
    GlFormGroup,
    GlFormRadioGroup,
    GlLink,
    GlToggle,
  },
  props: {
    open: {
      type: Boolean,
      required: true,
    },
    stage: {
      type: Object,
      required: false,
      default: null,
    },
    nextStage: {
      type: Object,
      required: false,
      default: null,
    },
    statusNames: {
      type: Array,
      required: false,
      default: () => [],
    },
    statusesLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    usedStatuses: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    canCreateStatus: {
      type: Boolean,
      required: false,
      default: false,
    },
    statusSettingsPath: {
      type: String,
      required: false,
      default: '',
    },
    flows: {
      type: Array,
      required: false,
      default: () => [],
    },
    flowsLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    errors: {
      type: Array,
      required: false,
      default: () => [],
    },
    warnings: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: ['close', 'update-stage', 'toggle-enabled', 'create-status'],
  data() {
    return {
      statusSearch: '',
      ids: {
        status: uniqueId('dap-factory-status-'),
        flow: uniqueId('dap-factory-flow-'),
      },
    };
  },
  computed: {
    drawerHeaderHeight() {
      return getContentWrapperHeight();
    },
    title() {
      return this.stage ? STAGE_LABELS[this.stage.name] : '';
    },
    isReview() {
      return this.stage?.name === STAGE_REVIEW;
    },
    isStartAutomated() {
      return this.stage?.start === MODE_AUTOMATED;
    },
    isExitAutomated() {
      return this.stage?.exit === MODE_AUTOMATED;
    },
    showFlow() {
      return this.isStartAutomated;
    },
    flowDescription() {
      return this.isReview
        ? s__(
            'DapSoftwareFactory|The flow that runs when the reviewer requests changes on a merge request that a flow created. Use Duo Developer for the fix loop.',
          )
        : s__('DapSoftwareFactory|The flow that runs when work starts.');
    },
    startOptions() {
      return [
        {
          value: MODE_AUTOMATED,
          text: this.isReview
            ? s__('DapSoftwareFactory|Automatically, when the reviewer requests changes')
            : s__('DapSoftwareFactory|Automatically, when the work item arrives'),
        },
        { value: MODE_MANUAL, text: s__('DapSoftwareFactory|Manually, when a person acts') },
      ];
    },
    exitOptions() {
      return [
        {
          value: MODE_AUTOMATED,
          text: s__('DapSoftwareFactory|Automatically, when the flow succeeds'),
          disabled: !this.isStartAutomated || this.isReview,
        },
        { value: MODE_MANUAL, text: s__('DapSoftwareFactory|Manually, when a person moves it') },
      ];
    },
    // Says why the automated exit is disabled, which is otherwise only knowable by trying it.
    exitDescription() {
      if (this.isReview) {
        return s__(
          'DapSoftwareFactory|Review always exits manually, because a person merges the merge request.',
        );
      }

      return this.isStartAutomated
        ? ''
        : s__(
            'DapSoftwareFactory|An automated exit is available only when the start is automated.',
          );
    },
    availableStatusNames() {
      const names = this.statusNames.filter((name) => !this.usedStatuses[name.toLowerCase()]);

      if (this.stage?.status && !names.includes(this.stage.status)) {
        names.unshift(this.stage.status);
      }

      return names;
    },
    statusItems() {
      const search = this.statusSearch.trim().toLowerCase();

      return this.availableStatusNames
        .filter((name) => !search || name.toLowerCase().includes(search))
        .map((name) => ({ value: name, text: name }));
    },
    selectedFlowId() {
      const flow = this.stage?.flow;

      if (flow === null || flow === undefined) return null;

      return (
        this.flows.find(
          ({ id, foundationalFlowReference }) =>
            String(id) === String(flow) || foundationalFlowReference === flow,
        )?.id ?? flow
      );
    },
    flowItems() {
      const items = this.flows.map(({ id, name }) => ({ value: id, text: name }));

      if (
        this.flowsLoading ||
        this.selectedFlowId === null ||
        items.some(({ value }) => value === this.selectedFlowId)
      ) {
        return items;
      }

      return [
        {
          value: this.selectedFlowId,
          // The listbox renders this as text, which escapes it, so sprintf must not.
          text: sprintf(
            s__('DapSoftwareFactory|Unknown flow (%{flow})'),
            { flow: this.selectedFlowId },
            false,
          ),
        },
        ...items,
      ];
    },
    selectedFlowText() {
      return (
        this.flowItems.find(({ value }) => value === this.selectedFlowId)?.text ||
        s__('DapSoftwareFactory|Select a flow')
      );
    },
    nextStageText() {
      if (!this.nextStage) {
        return s__(
          'DapSoftwareFactory|No later stage is active, so an automated exit has nowhere to move the work item.',
        );
      }

      const stage = STAGE_LABELS[this.nextStage.name];

      if (!this.nextStage.status) {
        return sprintf(s__('DapSoftwareFactory|Moves to %{stage}'), { stage }, false);
      }

      // Vue escapes this on the way into the DOM, so sprintf must not escape it first.
      return sprintf(
        s__('DapSoftwareFactory|Moves to %{stage} (%{status})'),
        { stage, status: this.nextStage.status },
        false,
      );
    },
    visibleFields() {
      if (!this.stage || this.stage.skipped) return [];

      return [
        'start',
        'exit',
        ...(this.showFlow ? ['flow'] : []),
        ...(this.isExitAutomated ? ['mark_merge_requests_ready'] : []),
      ];
    },
    fieldErrors() {
      return this.messagesByField(this.errors);
    },
    fieldWarnings() {
      return this.messagesByField(this.warnings);
    },
    otherErrors() {
      return this.messagesWithoutField(this.errors);
    },
    otherWarnings() {
      return this.messagesWithoutField(this.warnings);
    },
  },
  watch: {
    'stage.name': function resetSearch() {
      this.statusSearch = '';
    },
  },
  methods: {
    messagesByField(messages) {
      if (!this.stage) return {};

      return {
        status: messageTextFor(messages, statusMessagePath(this.stage.name)),
        ...Object.fromEntries(
          this.visibleFields.map((field) => [
            field,
            messageTextFor(messages, stageMessagePath(this.stage.name, field)),
          ]),
        ),
      };
    },
    messagesWithoutField(messages) {
      if (!this.stage) return [];

      const shown = this.visibleFields.map((field) => stageMessagePath(this.stage.name, field));

      return messagesUnder(messages, stageMessagePath(this.stage.name)).filter(
        ({ path }) => !shown.includes(path),
      );
    },
    stateFor(message) {
      return message ? false : null;
    },
    // GlFormGroup's state reaches its own feedback text but not a listbox toggle inside it.
    invalidToggleClass(message) {
      return message ? '!gl-shadow-inner-1-red-400' : undefined;
    },
    onToggleEnabled(enabled) {
      if (!enabled) {
        this.$emit('toggle-enabled', { enabled });
        return;
      }

      const flow = findDefaultFlowId(this.flows, this.stage.name);

      this.$emit('toggle-enabled', {
        enabled,
        settings: { ...STAGE_DEFAULT_SETTINGS[this.stage.name], ...(flow ? { flow } : {}) },
      });
    },
    onStartChange(start) {
      if (start === MODE_MANUAL) {
        this.$emit('update-stage', {
          start,
          exit: MODE_MANUAL,
          flow: null,
          mark_merge_requests_ready: null,
        });
        return;
      }

      this.$emit('update-stage', {
        start,
        flow: this.stage.flow ?? findDefaultFlowId(this.flows, this.stage.name),
      });
    },
    onExitChange(exit) {
      this.$emit(
        'update-stage',
        exit === MODE_MANUAL ? { exit, mark_merge_requests_ready: null } : { exit },
      );
    },
    onStatusSearch(term) {
      this.statusSearch = term;
    },
    onCreateStatus() {
      this.$refs.statusListbox?.close();
      this.$emit('create-status', this.statusSearch.trim());
    },
  },
  DRAWER_Z_INDEX,
};
</script>

<template>
  <gl-drawer
    :open="open"
    :header-height="drawerHeaderHeight"
    :z-index="$options.DRAWER_Z_INDEX"
    header-sticky
    @close="$emit('close')"
  >
    <template #title>
      <h2 class="gl-m-0 gl-text-size-h2">{{ title }}</h2>
    </template>

    <div v-if="stage" class="gl-flex gl-flex-col gl-gap-5">
      <gl-alert
        v-if="otherErrors.length"
        variant="danger"
        :dismissible="false"
        data-testid="stage-drawer-errors"
      >
        <ul class="gl-mb-0 gl-pl-5">
          <li v-for="(error, index) in otherErrors" :key="index">{{ error.message }}</li>
        </ul>
      </gl-alert>

      <gl-alert
        v-if="otherWarnings.length"
        variant="warning"
        :dismissible="false"
        data-testid="stage-drawer-warnings"
      >
        <ul class="gl-mb-0 gl-pl-5">
          <li v-for="(warning, index) in otherWarnings" :key="index">{{ warning.message }}</li>
        </ul>
      </gl-alert>

      <gl-toggle
        :value="!stage.skipped"
        :label="s__('DapSoftwareFactory|Enable stage')"
        data-testid="enable-toggle"
        @change="onToggleEnabled"
      />

      <template v-if="!stage.skipped">
        <gl-form-group
          :label="s__('DapSoftwareFactory|Status')"
          :label-for="ids.status"
          :invalid-feedback="fieldErrors.status"
          :state="stateFor(fieldErrors.status)"
          class="gl-mb-0"
          data-testid="status-form-group"
        >
          <gl-collapsible-listbox
            ref="statusListbox"
            :toggle-id="ids.status"
            :items="statusItems"
            :selected="stage.status"
            :toggle-text="stage.status || s__('DapSoftwareFactory|Select a status')"
            :toggle-class="invalidToggleClass(fieldErrors.status)"
            :loading="statusesLoading"
            :no-results-text="s__('DapSoftwareFactory|No available statuses')"
            searchable
            block
            data-testid="status-listbox"
            @search="onStatusSearch"
            @select="$emit('update-stage', { status: $event })"
          >
            <template v-if="canCreateStatus || statusSettingsPath" #footer>
              <div class="gl-border-t gl-px-2 gl-py-2">
                <gl-button
                  v-if="canCreateStatus"
                  category="tertiary"
                  icon="plus"
                  block
                  class="!gl-justify-start"
                  data-testid="create-status-button"
                  @click="onCreateStatus"
                >
                  {{ s__('DapSoftwareFactory|Create status') }}
                </gl-button>
                <p v-else class="gl-mb-0 gl-px-3 gl-py-2 gl-text-sm gl-text-subtle">
                  {{ s__('DapSoftwareFactory|Ask a group Owner to add statuses.') }}
                  <gl-link :href="statusSettingsPath" data-testid="status-settings-link">
                    {{ s__('DapSoftwareFactory|View statuses') }}
                  </gl-link>
                </p>
              </div>
            </template>
          </gl-collapsible-listbox>
          <template v-if="fieldWarnings.status" #description>
            <span class="gl-text-warning" data-testid="status-warning">
              {{ fieldWarnings.status }}
            </span>
          </template>
        </gl-form-group>

        <gl-form-group
          :label="s__('DapSoftwareFactory|Start')"
          :invalid-feedback="fieldErrors.start"
          :state="stateFor(fieldErrors.start)"
          class="gl-mb-0"
          data-testid="start-form-group"
        >
          <gl-form-radio-group
            :checked="stage.start"
            :options="startOptions"
            data-testid="start-radio-group"
            @change="onStartChange"
          />
          <template v-if="fieldWarnings.start" #description>
            <span class="gl-text-warning" data-testid="start-warning">
              {{ fieldWarnings.start }}
            </span>
          </template>
        </gl-form-group>

        <gl-form-group
          :label="s__('DapSoftwareFactory|Exit')"
          :invalid-feedback="fieldErrors.exit"
          :state="stateFor(fieldErrors.exit)"
          class="gl-mb-0"
          data-testid="exit-form-group"
        >
          <gl-form-radio-group
            :checked="stage.exit"
            :options="exitOptions"
            data-testid="exit-radio-group"
            @change="onExitChange"
          />
          <p v-if="isExitAutomated" class="gl-mb-0 gl-mt-2 gl-text-subtle" data-testid="next-stage">
            {{ nextStageText }}
          </p>
          <template v-if="fieldWarnings.exit || exitDescription" #description>
            <span
              v-if="fieldWarnings.exit"
              class="gl-mb-2 gl-block gl-text-warning"
              data-testid="exit-warning"
            >
              {{ fieldWarnings.exit }}
            </span>
            {{ exitDescription }}
          </template>
        </gl-form-group>

        <gl-form-group
          v-if="showFlow"
          :label="s__('DapSoftwareFactory|Flow')"
          :label-for="ids.flow"
          :invalid-feedback="fieldErrors.flow"
          :state="stateFor(fieldErrors.flow)"
          class="gl-mb-0"
          data-testid="flow-form-group"
        >
          <gl-collapsible-listbox
            :toggle-id="ids.flow"
            :items="flowItems"
            :selected="selectedFlowId"
            :toggle-text="selectedFlowText"
            :toggle-class="invalidToggleClass(fieldErrors.flow)"
            :loading="flowsLoading"
            block
            data-testid="flow-listbox"
            @select="$emit('update-stage', { flow: $event })"
          />
          <template #description>
            <span
              v-if="fieldWarnings.flow"
              class="gl-mb-2 gl-block gl-text-warning"
              data-testid="flow-warning"
            >
              {{ fieldWarnings.flow }}
            </span>
            {{ flowDescription }}
          </template>
        </gl-form-group>

        <gl-form-group
          v-if="isExitAutomated"
          :label="s__('DapSoftwareFactory|Merge requests')"
          :invalid-feedback="fieldErrors.mark_merge_requests_ready"
          :state="stateFor(fieldErrors.mark_merge_requests_ready)"
          label-sr-only
          class="gl-mb-0"
          data-testid="mark-ready-form-group"
        >
          <gl-form-checkbox
            :checked="stage.markMergeRequestsReady"
            @change="$emit('update-stage', { mark_merge_requests_ready: $event })"
          >
            {{ s__('DapSoftwareFactory|Mark merge requests ready when the flow finishes') }}
          </gl-form-checkbox>
          <template v-if="fieldWarnings.mark_merge_requests_ready" #description>
            <span class="gl-text-warning" data-testid="mark-ready-warning">
              {{ fieldWarnings.mark_merge_requests_ready }}
            </span>
          </template>
        </gl-form-group>
      </template>
    </div>
  </gl-drawer>
</template>
