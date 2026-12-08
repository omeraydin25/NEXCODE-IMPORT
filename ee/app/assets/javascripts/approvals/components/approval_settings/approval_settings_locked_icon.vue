<script>
import { uniqueId } from 'lodash-es';
import { GlIcon, GlPopover } from '@gitlab/ui';

export default {
  name: 'ApprovalSettingsLockedIcon',
  components: {
    GlIcon,
    GlPopover,
  },
  props: {
    lockedText: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    lockIconId() {
      return uniqueId('approval-settings-lock-icon-');
    },
  },
};
</script>

<template>
  <span>
    <gl-icon :id="lockIconId" data-testid="lock-icon" name="lock" />
    <gl-popover
      :target="lockIconId"
      container="viewport"
      placement="top"
      :title="__('Setting enforced')"
      triggers="hover focus"
      :content="lockedText"
    />
  </span>
</template>
