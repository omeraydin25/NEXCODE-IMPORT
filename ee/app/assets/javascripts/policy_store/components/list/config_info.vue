<script>
import { GlBadge } from '@gitlab/ui';
import { s__ } from '~/locale';
import { ACTIONS } from '../../catalog/actions';
import { RULES } from '../../catalog/rules';
import { resolveCatalogEntry } from '../../catalog/helpers';
import { deserializePolicyData } from '../editor/serializer';
import { modeDescription, modeLabel, modeVariant, statusLabel, statusVariant } from './utils';
import ConfigInfoSection from './config_info_section.vue';

export default {
  name: 'PolicyConfigInfo',
  components: {
    ConfigInfoSection,
    GlBadge,
  },
  props: {
    policy: {
      type: Object,
      required: true,
    },
  },
  computed: {
    sections() {
      const { rules, ruleConfigs, actions, actionConfigs } = deserializePolicyData(this.policy);

      return [
        {
          testid: 'rules',
          label: s__('PolicyStore|Rules'),
          emptyLabel: s__('PolicyStore|No rules configured'),
          entries: rules.map((id) => resolveCatalogEntry(RULES, id, ruleConfigs[id])),
        },
        {
          testid: 'actions',
          label: s__('PolicyStore|Actions'),
          emptyLabel: s__('PolicyStore|No actions configured'),
          entries: actions.map((id) => resolveCatalogEntry(ACTIONS, id, actionConfigs[id])),
        },
      ];
    },
  },
  methods: {
    modeDescription,
    modeLabel,
    modeVariant,
    statusLabel,
    statusVariant,
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-4 gl-py-3" data-testid="config-info">
    <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-5">
      <span>
        <span class="gl-mr-2 gl-text-sm gl-font-semibold">{{ s__('PolicyStore|Mode') }}</span>
        <gl-badge :variant="modeVariant(policy.mode)" data-testid="config-info-mode">
          {{ modeLabel(policy.mode) }}
        </gl-badge>
        <span class="gl-ml-2 gl-text-sm gl-text-subtle" data-testid="config-info-mode-description">
          {{ modeDescription(policy.mode) }}
        </span>
      </span>
      <span>
        <span class="gl-mr-2 gl-text-sm gl-font-semibold">{{ s__('PolicyStore|Status') }}</span>
        <gl-badge :variant="statusVariant(policy.status)" data-testid="config-info-status">
          {{ statusLabel(policy.status) }}
        </gl-badge>
      </span>
    </div>

    <config-info-section
      v-for="section in sections"
      :key="section.testid"
      :testid="`config-info-${section.testid}`"
      :label="section.label"
      :empty-label="section.emptyLabel"
      :entries="section.entries"
    />
  </div>
</template>
