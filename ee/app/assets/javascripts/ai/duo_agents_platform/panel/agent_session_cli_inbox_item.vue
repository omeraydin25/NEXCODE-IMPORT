<script>
import { GlIcon } from '@gitlab/ui';
import { s__ } from '~/locale';
import InboxRow from './inbox_row.vue';
import {
  isApprovalPendingReadOnlyWebSession,
  readOnlyWebSessionApproveHint,
} from './read_only_sessions';

// A CLI session that is idle or waiting on approval: nothing to decide on the web, so the
// row shows where it lives instead of a status that reads like a call to action.
export default {
  name: 'AgentSessionCliInboxItem',
  components: { GlIcon, InboxRow },
  props: {
    item: {
      required: true,
      type: Object,
    },
  },
  computed: {
    note() {
      if (isApprovalPendingReadOnlyWebSession(this.item)) {
        return readOnlyWebSessionApproveHint(this.item);
      }
      return s__('DuoAgentPlatform|Read-only on the web');
    },
  },
};
</script>
<template>
  <inbox-row :item="item">
    <template #icon>
      <gl-icon
        name="terminal"
        class="gl-text-subtle"
        aria-hidden="true"
        data-testid="item-cli-icon"
      />
    </template>
    <template #status>
      <span class="gl-shrink-0 gl-font-semibold gl-text-subtle" data-testid="item-cli-label">{{
        s__('DuoAgentPlatform|CLI')
      }}</span>
    </template>
    <div class="gl-min-w-0 gl-truncate gl-text-subtle" data-testid="item-cli-readonly-note">
      {{ note }}
    </div>
  </inbox-row>
</template>
