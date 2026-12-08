<script>
import { GlAvatarLabeled } from '@gitlab/ui';

export default {
  name: 'SidebarAssignee',
  components: {
    GlAvatarLabeled,
  },
  props: {
    user: {
      type: Object,
      required: true,
    },
  },
};
</script>

<template>
  <gl-avatar-labeled
    data-testid="assigneeDropdownItem"
    :size="32"
    :src="user.avatar_url"
    :entity-name="user.username"
    :label="user.name"
    :sub-label="`@${user.username}`"
  />
</template>
