<script>
import { GlDisclosureDropdownItem } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';

import AbuseCategorySelector from '~/abuse_reports/components/abuse_category_selector.vue';
import { s__ } from '~/locale';

export default {
  name: 'ReportAbuseDropdownItem',
  components: {
    GlDisclosureDropdownItem,
    MountingPortal,
    AbuseCategorySelector,
  },
  inject: ['reportedUserId', 'reportedFromUrl'],
  data() {
    return {
      open: false,
    };
  },
  computed: {
    item() {
      return {
        text: s__('ReportAbuse|Report abuse'),
        extraAttrs: { class: 'dropdown-item' },
      };
    },
  },
  methods: {
    toggleDrawer(open) {
      this.open = open;
    },
  },
};
</script>
<template>
  <span>
    <gl-disclosure-dropdown-item :item="item" @action="toggleDrawer(true)" />

    <mounting-portal mount-to="#js-report-abuse-drawer" name="abuse-category-selector" append>
      <abuse-category-selector
        :reported-user-id="reportedUserId"
        :reported-from-url="reportedFromUrl"
        :show-drawer="open"
        @close-drawer="toggleDrawer(false)"
      />
    </mounting-portal>
  </span>
</template>
