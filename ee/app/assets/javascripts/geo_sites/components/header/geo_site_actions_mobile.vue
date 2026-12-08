<script>
import { GlDisclosureDropdown } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapGetters } from 'vuex';
import { __ } from '~/locale';

export default {
  name: 'GeoSiteActionsMobile',
  components: {
    GlDisclosureDropdown,
  },
  props: {
    site: {
      type: Object,
      required: true,
    },
  },
  emits: ['remove'],
  computed: {
    ...mapGetters(['canRemoveSite']),
    dropdownItems() {
      return [
        {
          text: __('Edit'),
          href: this.site.webEditUrl,
        },
        {
          text: __('Remove'),
          action: () => {
            this.$emit('remove');
          },
          extraAttrs: {
            'data-testid': 'geo-mobile-remove-action',
            class: this.dropdownRemoveClass,
            disabled: !this.canRemoveSite(this.site.id),
          },
        },
      ];
    },
    dropdownRemoveClass() {
      return this.canRemoveSite(this.site.id) ? '!gl-text-danger' : '!gl-text-disabled';
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown
    icon="ellipsis_v"
    :toggle-text="__('Actions')"
    text-sr-only
    category="tertiary"
    no-caret
    :items="dropdownItems"
  />
</template>
