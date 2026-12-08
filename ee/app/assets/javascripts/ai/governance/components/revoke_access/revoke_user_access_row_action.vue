<script>
import { GlDisclosureDropdown, GlTooltipDirective } from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { canOfferRevokeUserAccess } from 'ee/ai/governance/utils';
import RevokeUserAccessModal from './revoke_user_access_modal.vue';

export default {
  name: 'RevokeUserAccessRowAction',
  components: {
    GlDisclosureDropdown,
    RevokeUserAccessModal,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: {
    canRevokeUserAccess: { default: false },
  },
  props: {
    session: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      modalVisible: false,
      hasOpened: false,
      menuOpen: false,
    };
  },
  computed: {
    isOffered() {
      return canOfferRevokeUserAccess({
        glFeatures: this.glFeatures,
        canRevokeUserAccess: this.canRevokeUserAccess,
        session: this.session,
      });
    },
    // Names the session, so a screen reader does not announce the same menu on every row.
    // Starts with the tooltip's text, so voice control finds the menu by what is shown.
    toggleText() {
      return this.session.sessionId
        ? sprintf(s__('AiGovernance|More actions for session #%{id}'), {
            id: this.session.sessionId,
          })
        : __('More actions');
    },
    // Empty while the menu is open, so the tooltip does not cover the menu.
    tooltip() {
      return this.menuOpen ? '' : __('More actions');
    },
    items() {
      return [
        {
          text: s__('AiGovernance|Revoke user access'),
          variant: 'danger',
          action: this.open,
          extraAttrs: { 'data-testid': 'revoke-user-access-row-item' },
        },
      ];
    },
  },
  watch: {
    // The list reuses its rows when it pages or filters.
    session() {
      this.modalVisible = false;
    },
  },
  methods: {
    open() {
      this.hasOpened = true;
      this.modalVisible = true;
    },
    // The dialog returns focus to the menu item that opened it, which is gone by then.
    focusMenu() {
      this.$refs.menu?.focusToggle();
    },
  },
};
</script>

<template>
  <div v-if="isOffered">
    <!-- Fixed positioning renders the menu in the page body, so a scrolling table cannot clip it. -->
    <gl-disclosure-dropdown
      ref="menu"
      v-gl-tooltip="tooltip"
      icon="ellipsis_v"
      no-caret
      category="tertiary"
      placement="bottom-end"
      positioning-strategy="fixed"
      text-sr-only
      :toggle-text="toggleText"
      :items="items"
      @shown="menuOpen = true"
      @hidden="menuOpen = false"
    />

    <revoke-user-access-modal
      v-if="hasOpened"
      :session="session"
      :visible="modalVisible"
      @hide="modalVisible = false"
      @hidden="focusMenu"
    />
  </div>
</template>
