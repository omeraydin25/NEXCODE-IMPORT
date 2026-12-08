<script>
import { GlBadge, GlTooltipDirective } from '@gitlab/ui';
import { isWithin2Weeks } from '~/vue_shared/access_tokens/utils';

export default {
  name: 'PersonalAccessTokenStatusBadge',
  components: {
    GlBadge,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    token: {
      type: Object,
      required: true,
    },
  },
  computed: {
    isTokenRevoked() {
      return this.token.revoked;
    },
    isTokenExpired() {
      return !this.token.active && !this.token.revoked;
    },
    isTokenExpiringSoon() {
      if (this.token.expiresAt) {
        return this.token.active && isWithin2Weeks(this.token.expiresAt);
      }

      return false;
    },
  },
};
</script>

<template>
  <gl-badge v-if="isTokenRevoked" icon="remove" variant="danger">
    {{ s__('AccessTokens|Revoked') }}
  </gl-badge>
  <gl-badge v-else-if="isTokenExpired" icon="time-out">
    {{ s__('AccessTokens|Expired') }}
  </gl-badge>
  <gl-badge
    v-else-if="isTokenExpiringSoon"
    v-gl-tooltip.d0="s__('AccessTokens|Token expires in less than two weeks.')"
    icon="expire"
    variant="warning"
  >
    {{ s__('AccessTokens|Expiring soon') }}
  </gl-badge>
</template>
