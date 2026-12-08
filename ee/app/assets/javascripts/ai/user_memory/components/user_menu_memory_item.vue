<script>
import { GlDisclosureDropdownItem } from '@gitlab/ui';
import { s__ } from '~/locale';
import { userSettingsMemoryPath } from 'ee/lib/utils/path_helpers/user_settings';
import { USER_MENU_TRACKING_DEFAULTS } from '~/super_sidebar/constants';

export default {
  name: 'UserMenuMemoryItem',
  components: {
    GlDisclosureDropdownItem,
  },
  item: {
    text: s__('DuoUserMemory|Memory'),
    href: userSettingsMemoryPath({ organizationPath: null }),
    extraAttrs: {
      ...USER_MENU_TRACKING_DEFAULTS,
      'data-track-label': 'user_memory',
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown-item
    :item="$options.item"
    icon="bookmark"
    data-testid="user-memory-item"
  />
</template>
