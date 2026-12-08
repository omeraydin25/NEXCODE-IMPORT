<script>
import { GlIcon } from '@gitlab/ui';
import { s__, __ } from '~/locale';
import { getTimeago } from '~/lib/utils/datetime_utility';
import { EXCLUSION_TYPE_MAP } from '../constants';
import Detail from './exclusion_detail.vue';

export default {
  name: 'ExclusionDetails',
  components: { GlIcon, Detail },
  props: {
    exclusion: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  computed: {
    type() {
      return EXCLUSION_TYPE_MAP[this.exclusion.type]?.text || '';
    },
    content() {
      return this.exclusion.value;
    },
    description() {
      return this.exclusion.description || __('None');
    },
    enforcement() {
      return s__('SecurityExclusions|Secret push protection');
    },
    status() {
      return this.exclusion.active ? __('Enabled') : __('Disabled');
    },
    iconName() {
      return this.exclusion.active ? 'check-circle-filled' : 'dash-circle';
    },
    statusClass() {
      return this.exclusion.active ? 'gl-text-success' : 'gl-text-info';
    },
    createdAt() {
      return getTimeago().format(this.exclusion.createdAt);
    },
    updatedAt() {
      return getTimeago().format(this.exclusion.updatedAt);
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-5">
    <detail :label="s__('SecurityExclusions|Type')" :value="type" />
    <detail :label="s__('SecurityExclusions|Value')" :value="content" />
    <detail :label="s__('SecurityExclusions|Description')" :value="description" />
    <detail :label="s__('SecurityExclusions|Enforcement')">
      <gl-icon name="check" variant="success" />
      {{ enforcement }}
    </detail>
    <detail :label="s__('SecurityExclusions|Status')">
      <span :class="statusClass"> <gl-icon :name="iconName" /> {{ status }} </span>
    </detail>
    <detail :label="s__('SecurityExclusions|Created')" :value="createdAt" />
    <detail :label="s__('SecurityExclusions|Updated')" :value="updatedAt" />
  </div>
</template>
