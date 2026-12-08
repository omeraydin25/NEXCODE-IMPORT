<script>
import {
  GlFormCheckbox,
  GlFormGroup,
  GlFormInput,
  GlLink,
  GlSprintf,
  GlTooltipDirective,
} from '@gitlab/ui';
import { s__ } from '~/locale';
import { duoFlowHelpPath } from '~/ai/constants';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import { helpPagePath } from '~/helpers/help_page_helper';
import { isLocked, lockIconProps } from '../readiness/group_readiness';
import FoundationalFlowPicker from './foundational_flow_picker.vue';

export default {
  name: 'DuoFlowSettings',
  components: {
    CascadingLockIcon,
    GlFormCheckbox,
    GlFormGroup,
    GlFormInput,
    GlLink,
    GlSprintf,
    FoundationalFlowPicker,
  },

  directives: {
    tooltip: GlTooltipDirective,
  },
  inject: {
    isGroupSettings: {},
    isSaaS: {},
    duoRemoteFlowsCascadingSettings: {},
    duoFoundationalFlowsCascadingSettings: {},
    duoScheduledTriggersCascadingSettings: {},
    availableFoundationalFlows: { default: () => [] },
  },
  props: {
    disabledCheckbox: {
      type: Boolean,
      required: true,
    },
    duoRemoteFlowsAvailability: {
      type: Boolean,
      required: true,
    },
    duoFoundationalFlowsAvailability: {
      type: Boolean,
      required: true,
    },
    duoScheduledTriggersAvailability: {
      type: Boolean,
      required: true,
    },
    selectedFoundationalFlowIds: {
      type: Array,
      required: false,
      default: () => [],
    },
    duoWorkflowsDefaultImageRegistry: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: [
    'change',
    'change-default-image-registry',
    'change-foundational-flows',
    'change-scheduled-triggers',
    'change-selected-flow-ids',
    'change-duo-template-project',
    'consent-given',
  ],
  data() {
    return {
      localSelectedFlowIds: this.selectedFoundationalFlowIds,
      defaultImageRegistry: this.duoWorkflowsDefaultImageRegistry,
    };
  },
  computed: {
    flowEnabled: {
      get() {
        return this.duoRemoteFlowsAvailability;
      },
      set(val) {
        this.$emit('change', val);
      },
    },
    foundationalFlowsEnabled: {
      get() {
        return this.duoFoundationalFlowsAvailability;
      },
      set(val) {
        this.$emit('change-foundational-flows', val);
        if (!val) {
          this.localSelectedFlowIds = [];
          this.$emit('change-selected-flow-ids', []);
        }
      },
    },
    scheduledTriggersEnabled: {
      get() {
        return this.duoScheduledTriggersAvailability;
      },
      set(val) {
        this.$emit('change-scheduled-triggers', val);
      },
    },
    description() {
      return this.isGroupSettings
        ? s__(
            'AiPowered|Allow GitLab Duo agents to execute flows in this group and its subgroups and projects. %{linkStart}What are flows%{linkEnd}?',
          )
        : s__(
            'AiPowered|Allow GitLab Duo agents to execute flows for the instance. %{linkStart}What are flows%{linkEnd}?',
          );
    },
    foundationalFlowsDescription() {
      return this.isGroupSettings
        ? s__(
            'AiPowered|Allow GitLab Duo agents to execute foundational flows in this group and its subgroups and projects.',
          )
        : s__('AiPowered|Allow GitLab Duo agents to execute foundational flows for the instance.');
    },
    scheduledTriggersDescription() {
      return this.isGroupSettings
        ? s__(
            'AiPowered|Allow flows in this group and its subgroups and projects to run on a schedule. Turning this off stops scheduled automations but keeps existing schedules, and does not cancel runs already in progress.',
          )
        : s__(
            'AiPowered|Allow flows to run on a schedule for the instance. Turning this off stops scheduled automations but keeps existing schedules, and does not cancel runs already in progress.',
          );
    },
    hasAvailableFoundationalFlows() {
      return this.availableFoundationalFlows.length > 0;
    },
    disabledFlowCheckbox() {
      return this.disabledCheckbox || !this.flowEnabled;
    },
    disabledFoundationalFlows() {
      return this.disabledFlowCheckbox || !this.foundationalFlowsEnabled;
    },
    showCascadingButton() {
      return isLocked(this.duoRemoteFlowsCascadingSettings);
    },
    showCascadingButtonFoundationalFlows() {
      return isLocked(this.duoFoundationalFlowsCascadingSettings);
    },
    showCascadingButtonScheduledTriggers() {
      return isLocked(this.duoScheduledTriggersCascadingSettings);
    },
    shouldShowImageRegistryInput() {
      return !this.isGroupSettings && !this.isSaaS;
    },
  },
  methods: {
    lockIconProps,
    onFlowSelectionChanged(flowIds) {
      this.localSelectedFlowIds = flowIds;
      this.$emit('change-selected-flow-ids', flowIds);
    },
    onDefaultImageRegistryChanged() {
      this.$emit('change-default-image-registry', this.defaultImageRegistry);
    },
  },
  duoFlowHelpPath,
  duoFlowPrerequisitesHelpPath: helpPagePath('user/duo_agent_platform/flows/_index.md', {
    anchor: 'prerequisites',
  }),
};
</script>
<template>
  <div>
    <h2 class="gl-heading-3 gl-mb-2 gl-mt-5" data-testid="flows-subsection-header">
      {{ s__('AiPowered|Flows') }}
    </h2>
    <p class="gl-text-subtle" data-testid="flows-subsection-description">
      {{ s__('AiPowered|Combine one or more agents to solve a complex problem.') }}
    </p>
    <gl-form-group :label="__('Flow execution')">
      <gl-form-checkbox
        v-model="flowEnabled"
        data-testid="duo-flow-features-checkbox"
        :disabled="disabledCheckbox || showCascadingButton"
      >
        <div class="gl-flex">
          <span
            id="duo-flow-checkbox-label"
            v-tooltip:[disabledCheckbox]="
              s__('AiPowered|This setting only applies when GitLab Duo is available.')
            "
            >{{ s__('DuoAgentPlatform|Allow flow execution') }}</span
          >
          <cascading-lock-icon
            v-if="showCascadingButton"
            v-bind="lockIconProps(duoRemoteFlowsCascadingSettings)"
            class="gl-flex gl-h-0 gl-items-center gl-self-center"
          />
        </div>
        <template #help>
          <gl-sprintf :message="description">
            <template #link="{ content }">
              <gl-link :href="$options.duoFlowHelpPath" target="_blank">{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </template>
      </gl-form-checkbox>
      <gl-form-checkbox
        v-model="foundationalFlowsEnabled"
        data-testid="duo-foundational-flows-features-checkbox"
        :disabled="disabledFlowCheckbox || showCascadingButtonFoundationalFlows"
      >
        <div class="gl-flex">
          <span
            id="duo-flow-checkbox-label"
            v-tooltip:[disabledFlowCheckbox]="
              s__('AiPowered|This setting only applies when flow execution is on.')
            "
            >{{ s__('DuoAgentPlatform|Allow foundational flows') }}</span
          >
          <cascading-lock-icon
            v-if="showCascadingButtonFoundationalFlows"
            v-bind="lockIconProps(duoFoundationalFlowsCascadingSettings)"
            class="gl-flex gl-h-0 gl-items-center gl-self-center"
          />
        </div>
        <template #help>
          {{ foundationalFlowsDescription }}
          <gl-sprintf
            :message="
              s__(
                'AiPowered|To add members to the group that contains the project, see the %{linkStart}prerequisites%{linkEnd}.',
              )
            "
          >
            <template #link="{ content }">
              <gl-link :href="$options.duoFlowPrerequisitesHelpPath">{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </template>
      </gl-form-checkbox>

      <foundational-flow-picker
        v-if="hasAvailableFoundationalFlows"
        v-show="foundationalFlowsEnabled"
        :value="localSelectedFlowIds"
        :disabled="disabledFoundationalFlows || showCascadingButtonFoundationalFlows"
        @input="onFlowSelectionChanged"
        @consent-given="$emit('consent-given')"
      />

      <gl-form-checkbox
        v-model="scheduledTriggersEnabled"
        data-testid="duo-scheduled-triggers-checkbox"
        :disabled="disabledFlowCheckbox || showCascadingButtonScheduledTriggers"
      >
        <div class="gl-flex">
          <span
            v-tooltip:[disabledFlowCheckbox]="
              s__('AiPowered|This setting only applies when flow execution is on.')
            "
            >{{ s__('DuoAgentPlatform|Allow scheduled automations') }}</span
          >
          <cascading-lock-icon
            v-if="showCascadingButtonScheduledTriggers"
            v-bind="lockIconProps(duoScheduledTriggersCascadingSettings)"
            class="gl-flex gl-h-0 gl-items-center gl-self-center"
          />
        </div>
        <template #help>
          {{ scheduledTriggersDescription }}
        </template>
      </gl-form-checkbox>

      <div v-if="shouldShowImageRegistryInput" class="gl-mt-5">
        <label for="duo-workflows-default-image-registry">
          {{ s__('DuoAgentPlatform|Image registry') }}
        </label>
        <gl-form-input
          id="duo-workflows-default-image-registry"
          v-model="defaultImageRegistry"
          name="application_setting[duo_workflows_default_image_registry]"
          type="text"
          :placeholder="s__('AiPowered|registry.gitlab.com')"
          :disabled="disabledFoundationalFlows"
          data-testid="duo-workflows-default-image-registry-input"
          @input="onDefaultImageRegistryChanged"
        />
        <p class="gl-mb-0 gl-mt-2 gl-text-subtle">
          {{
            s__(
              'AiPowered|Container registry for the foundational flow image. Enter a registry hostname (for example, "registry.example.com"). To use the default image from the registry, enter a path prefix that ends in "/" (for example, "harbor.example.com/proxy/"). To use the full image reference, add the path (for example, "registry.example.com/group/project/image:tag"). To use "registry.gitlab.com", leave blank.',
            )
          }}
        </p>
      </div>
    </gl-form-group>
  </div>
</template>
