<script>
import { GlToggle } from '@gitlab/ui';
import { s__ } from '~/locale';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import DuoReadinessSection from '~/ai/settings/readiness/components/duo_readiness_section.vue';
import { STATUS_DONE, STATUS_TODO } from '~/ai/settings/readiness/constants';
import { lockIconProps } from '../group_readiness';
import DuoGroupReadinessMcpRow from './duo_group_readiness_mcp_row.vue';
import DuoReadinessOrbitRow from './duo_readiness_orbit_row.vue';

export default {
  name: 'DuoGroupAdditionalContextSection',
  components: {
    GlToggle,
    CascadingLockIcon,
    DuoReadinessRow,
    DuoReadinessSection,
    DuoGroupReadinessMcpRow,
    DuoReadinessOrbitRow,
  },
  inject: {
    onGeneralSettingsPage: { default: false },
    groupFullPath: { default: null },
    duoOrbit: { default: () => ({}) },
    // Only a top-level group holds the IDE access setting; subgroups read it.
    duoWorkflowMcpRootEnabled: { default: false },
    groupIsRoot: { default: true },
    rootAncestorCascadingSettings: { default: null },
    mcpServersAvailable: { default: false },
  },
  props: {
    // Whether this group can change IDE access: a top-level group whose owner
    // administers Duo Agent Platform, with the AI Catalog licensed.
    mcpAvailable: {
      type: Boolean,
      required: true,
    },
    mcpEnabled: {
      type: Boolean,
      required: true,
    },
    foundationOn: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  emits: ['mcp-change'],
  computed: {
    headingTag() {
      return this.onGeneralSettingsPage ? 'h4' : 'h2';
    },
    ideAccessOn() {
      return this.mcpAvailable ? this.mcpEnabled : this.duoWorkflowMcpRootEnabled;
    },
    ideAccessStatus() {
      return this.ideAccessOn && this.foundationOn ? STATUS_DONE : STATUS_TODO;
    },
    ideAccessLocked() {
      return !this.mcpAvailable && !this.groupIsRoot;
    },
    showIdeAccessToggle() {
      return this.mcpAvailable || this.ideAccessLocked;
    },
  },
  methods: {
    lockIconProps,
  },
  i18n: {
    // Doubles as the toggle label, so it stays shared.
    ideAccessTitle: s__('DuoAgentPlatform|IDE access'),
  },
};
</script>

<template>
  <duo-readiness-section
    :title="s__('DuoAgentPlatform|Additional context')"
    :subtitle="s__('DuoAgentPlatform|Features that give agents more context to work with.')"
    :heading-tag="headingTag"
    class="gl-mb-6"
    data-testid="additional-context-section"
  >
    <duo-readiness-orbit-row
      v-if="duoOrbit.rootGroupPath"
      group
      :orbit="duoOrbit"
      :full-path="groupFullPath"
      :foundation-on="foundationOn"
    />

    <duo-readiness-row
      :title="s__('DuoAgentPlatform|MCP tools')"
      :description="
        s__('DuoAgentPlatform|Agents can use MCP tools to connect to external data and services.')
      "
      data-testid="mcp-tools-row"
    />

    <duo-group-readiness-mcp-row v-if="mcpServersAvailable" nested :foundation-on="foundationOn" />

    <duo-readiness-row
      nested
      :title="$options.i18n.ideAccessTitle"
      :description="s__('DuoAgentPlatform|Allow the IDE to access external MCP tools.')"
      :status="ideAccessStatus"
      data-testid="ide-access-row"
    >
      <template v-if="ideAccessLocked" #title-icon>
        <cascading-lock-icon
          v-bind="lockIconProps(rootAncestorCascadingSettings)"
          :icon-size="12"
          class="gl-ml-1"
        />
      </template>
      <gl-toggle
        v-if="showIdeAccessToggle"
        :value="ideAccessOn"
        :disabled="ideAccessLocked"
        :label="$options.i18n.ideAccessTitle"
        label-position="hidden"
        data-testid="ide-access-toggle"
        @change="$emit('mcp-change', $event)"
      />
    </duo-readiness-row>
  </duo-readiness-section>
</template>
