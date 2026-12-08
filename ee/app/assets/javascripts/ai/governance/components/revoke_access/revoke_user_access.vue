<script>
import { GlButton } from '@gitlab/ui';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { canOfferRevokeUserAccess } from 'ee/ai/governance/utils';
import RevokeUserAccessModal from './revoke_user_access_modal.vue';

export default {
  name: 'RevokeUserAccess',
  components: {
    GlButton,
    RevokeUserAccessModal,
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
  },
  watch: {
    session() {
      this.modalVisible = false;
    },
  },
  methods: {
    open() {
      this.hasOpened = true;
      this.modalVisible = true;
    },
  },
};
</script>

<template>
  <div v-if="isOffered">
    <gl-button
      category="secondary"
      variant="danger"
      data-testid="revoke-user-access-button"
      @click="open"
    >
      {{ s__('AiGovernance|Revoke user access') }}
    </gl-button>

    <revoke-user-access-modal
      v-if="hasOpened"
      :session="session"
      :visible="modalVisible"
      @hide="modalVisible = false"
    />
  </div>
</template>
