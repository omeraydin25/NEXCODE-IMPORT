<script>
import { GlToggle } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__, sprintf } from '~/locale';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import { CODE_REVIEW_FLOW_REFERENCE } from '../../constants';
import FoundationalFlowPicker from '../../components/foundational_flow_picker.vue';
import { isLocked, lockIconProps, stepStatus } from '../group_readiness';
import DuoGroupReadinessRunnerRow from './duo_group_readiness_runner_row.vue';

export default {
  name: 'DuoGroupFlowsStep',
  components: {
    GlToggle,
    CascadingLockIcon,
    DuoReadinessRow,
    DuoGroupReadinessRunnerRow,
    FoundationalFlowPicker,
  },
  inject: {
    duoRemoteFlowsCascadingSettings: { default: null },
    duoFoundationalFlowsCascadingSettings: { default: null },
    duoScheduledTriggersCascadingSettings: { default: null },
    duoCustomFlowsCascadingSettings: { default: null },
    groupIsRoot: { default: true },
    rootAncestorName: { default: '' },
    availableFoundationalFlows: { default: () => [] },
    duoEnterpriseActive: { default: false },
    initialCodeReviewFlowConsentGiven: { default: false },
  },
  props: {
    remoteFlowsEnabled: {
      type: Boolean,
      required: true,
    },
    foundationalFlowsEnabled: {
      type: Boolean,
      required: true,
    },
    scheduledTriggersEnabled: {
      type: Boolean,
      required: true,
    },
    customFlowsEnabled: {
      type: Boolean,
      required: true,
    },
    selectedFoundationalFlowIds: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: [
    'change-remote-flows-enabled',
    'change-foundational-flows-enabled',
    'change-scheduled-triggers-enabled',
    'change-custom-flows-enabled',
    'change-selected-flow-ids',
    'consent-given',
    'runner-confirmed',
  ],
  data() {
    return {
      noteId: uniqueId('duo-group-flows-note-'),
      codeReviewConsentGiven: this.initialCodeReviewFlowConsentGiven,
    };
  },
  computed: {
    // A subgroup is sent only the flows its top-level group picked.
    flowsSelected() {
      if (this.groupIsRoot) return this.selectedFoundationalFlowIds.length > 0;

      return this.availableFoundationalFlows.length > 0;
    },
    // A selected flow the card does not list cannot run here, so it does not count as done.
    listedFlowsSelected() {
      if (!this.groupIsRoot) return this.flowsSelected;

      return this.availableFoundationalFlows.some((flow) =>
        this.selectedFoundationalFlowIds.includes(flow.reference),
      );
    },
    // The setting is written from the selection, but turning the platform off keeps the
    // selection while the setting goes off, so the status needs both.
    foundationalFlowsOn() {
      return this.remoteFlowsEnabled && this.foundationalFlowsEnabled && this.listedFlowsSelected;
    },
    scheduledTriggersOn() {
      return this.remoteFlowsEnabled && this.scheduledTriggersEnabled;
    },
    customFlowsOn() {
      return this.remoteFlowsEnabled && this.customFlowsEnabled;
    },
    nestedDisabled() {
      return !this.remoteFlowsEnabled;
    },
    remoteFlowsLocked() {
      return isLocked(this.duoRemoteFlowsCascadingSettings);
    },
    foundationalFlowsLocked() {
      return isLocked(this.duoFoundationalFlowsCascadingSettings);
    },
    scheduledTriggersLocked() {
      return isLocked(this.duoScheduledTriggersCascadingSettings);
    },
    customFlowsLocked() {
      return isLocked(this.duoCustomFlowsCascadingSettings);
    },
    showFlowsNote() {
      return !this.remoteFlowsEnabled && !this.remoteFlowsLocked;
    },
    nestedDescribedBy() {
      return this.showFlowsNote ? this.noteId : undefined;
    },
    // Only the top-level group picks flows; a subgroup shows the flows it picked.
    showFlowPicker() {
      return this.groupIsRoot && this.availableFoundationalFlows.length > 0;
    },
    // The subgroup's read-only list and its toggle render together: it cannot pick flows,
    // but it can turn the top-level group's flows off for itself.
    showFlowList() {
      return !this.groupIsRoot && this.availableFoundationalFlows.length > 0;
    },
    foundationalFlowsDescription() {
      if (this.groupIsRoot)
        return s__(
          'DuoAgentPlatform|Projects in this group can use flows built and maintained by GitLab.',
        );

      return sprintf(
        s__(
          'DuoAgentPlatform|Projects in this group can use these flows built and maintained by GitLab. Set by %{group}.',
        ),
        { group: this.rootAncestorName },
        false,
      );
    },
    // Code Review stays out of the default while it still needs its consent dialog, and so
    // does a flow that appeared after the group last saved.
    defaultFlowSelection() {
      const consentNeeded = this.duoEnterpriseActive && !this.codeReviewConsentGiven;

      return this.availableFoundationalFlows
        .filter((flow) => !flow.isNew)
        .map((flow) => flow.reference)
        .filter((reference) => !consentNeeded || reference !== CODE_REVIEW_FLOW_REFERENCE);
    },
  },
  methods: {
    lockIconProps,
    stepStatus,
    onConsentGiven() {
      this.codeReviewConsentGiven = true;
      this.$emit('consent-given');
    },
    onRemoteFlowsChanged(value) {
      this.$emit('change-remote-flows-enabled', value);

      if (!value || !this.showFlowPicker || this.foundationalFlowsLocked) return;

      if (this.flowsSelected) {
        // Flows picked earlier come back on with Flow execution.
        if (!this.foundationalFlowsEnabled) this.$emit('change-foundational-flows-enabled', true);
        return;
      }

      // With no flow picked, turning Flow execution on selects the default flows as a real list,
      // because saving an empty list turns every flow off.
      this.onFlowSelectionChanged(this.defaultFlowSelection);
    },
    onFlowSelectionChanged(flowIds) {
      this.$emit('change-selected-flow-ids', flowIds);

      const enabled = flowIds.length > 0;
      if (enabled !== this.foundationalFlowsEnabled) {
        this.$emit('change-foundational-flows-enabled', enabled);
      }
    },
  },
};
</script>

<template>
  <div>
    <duo-group-readiness-runner-row @runner-confirmed="$emit('runner-confirmed', $event)" />

    <duo-readiness-row
      :title="s__('DuoAgentPlatform|Flow execution')"
      :description="
        s__('DuoAgentPlatform|Flows combine one or more agents to solve a complex problem.')
      "
      :status="stepStatus(remoteFlowsEnabled)"
      data-testid="flow-execution-row"
    >
      <template v-if="remoteFlowsLocked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(duoRemoteFlowsCascadingSettings)"
          :icon-size="12"
          class="gl-ml-1"
        />
      </template>
      <template v-if="showFlowsNote" #note>
        <span :id="noteId">{{
          s__(
            'DuoAgentPlatform|Turn on Flow execution to change Foundational flows, Custom flows, and Scheduled automations.',
          )
        }}</span>
      </template>
      <gl-toggle
        :value="remoteFlowsEnabled"
        :disabled="remoteFlowsLocked"
        :label="s__('DuoAgentPlatform|Flow execution')"
        label-position="hidden"
        data-testid="flow-execution-toggle"
        @change="onRemoteFlowsChanged"
      />
    </duo-readiness-row>

    <duo-readiness-row
      nested
      :disabled="nestedDisabled"
      :title="s__('DuoAgentPlatform|Foundational flows')"
      :description="foundationalFlowsDescription"
      :status="stepStatus(foundationalFlowsOn)"
      data-testid="foundational-flows-row"
    >
      <template v-if="foundationalFlowsLocked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(duoFoundationalFlowsCascadingSettings)"
          :icon-size="12"
          class="gl-ml-1"
        />
      </template>
      <gl-toggle
        v-if="showFlowList"
        :value="foundationalFlowsOn"
        :disabled="nestedDisabled || foundationalFlowsLocked"
        :accessible-disabled="!foundationalFlowsLocked"
        :aria-describedby="nestedDescribedBy"
        :label="s__('DuoAgentPlatform|Foundational flows')"
        label-position="hidden"
        data-testid="foundational-flows-toggle"
        @change="$emit('change-foundational-flows-enabled', $event)"
      />
      <template v-if="showFlowPicker || showFlowList" #body>
        <foundational-flow-picker
          v-if="showFlowPicker"
          select-all
          :value="selectedFoundationalFlowIds"
          :disabled="nestedDisabled || foundationalFlowsLocked"
          :described-by="nestedDescribedBy"
          @input="onFlowSelectionChanged"
          @consent-given="onConsentGiven"
        />
        <ul
          v-else
          class="gl-m-0 gl-ml-5 gl-list-none gl-p-0"
          :class="{ 'gl-text-disabled': nestedDisabled }"
          data-testid="foundational-flow-list"
        >
          <li v-for="flow in availableFoundationalFlows" :key="flow.reference" class="gl-py-1">
            {{ flow.name }}
          </li>
        </ul>
      </template>
    </duo-readiness-row>

    <duo-readiness-row
      nested
      :disabled="nestedDisabled"
      :title="s__('DuoAgentPlatform|Custom flows')"
      :description="
        s__('AiPowered|Users with the Maintainer or Owner role for a project can create new flows.')
      "
      :status="stepStatus(customFlowsOn)"
      data-testid="custom-flows-row"
    >
      <template v-if="customFlowsLocked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(duoCustomFlowsCascadingSettings)"
          :icon-size="12"
          class="gl-ml-1"
        />
      </template>
      <gl-toggle
        :value="customFlowsOn"
        :disabled="nestedDisabled || customFlowsLocked"
        :accessible-disabled="!customFlowsLocked"
        :aria-describedby="nestedDescribedBy"
        :label="s__('DuoAgentPlatform|Custom flows')"
        label-position="hidden"
        data-testid="custom-flows-toggle"
        @change="$emit('change-custom-flows-enabled', $event)"
      />
    </duo-readiness-row>

    <duo-readiness-row
      nested
      :disabled="nestedDisabled"
      :title="s__('DuoAgentPlatform|Scheduled automations')"
      :description="
        s__(
          'DuoAgentPlatform|Flows in this group and its subgroups and projects can run on a schedule. Turning this off stops scheduled automations but keeps existing schedules, and does not cancel runs already in progress.',
        )
      "
      :status="stepStatus(scheduledTriggersOn)"
      data-testid="scheduled-triggers-row"
    >
      <template v-if="scheduledTriggersLocked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(duoScheduledTriggersCascadingSettings)"
          :icon-size="12"
          class="gl-ml-1"
        />
      </template>
      <gl-toggle
        :value="scheduledTriggersOn"
        :disabled="nestedDisabled || scheduledTriggersLocked"
        :accessible-disabled="!scheduledTriggersLocked"
        :aria-describedby="nestedDescribedBy"
        :label="s__('DuoAgentPlatform|Scheduled automations')"
        label-position="hidden"
        data-testid="scheduled-triggers-toggle"
        @change="$emit('change-scheduled-triggers-enabled', $event)"
      />
    </duo-readiness-row>
  </div>
</template>
