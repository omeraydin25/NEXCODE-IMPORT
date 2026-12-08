<script>
import { GlIcon, GlBadge } from '@gitlab/ui';

export default {
  name: 'PersonalAccessTokenLegacyScopes',
  components: { GlIcon, GlBadge },
  props: {
    scopes: {
      type: Array,
      required: true,
    },
  },
  methods: {
    formatScope(scope) {
      return scope.split('_').join(' ').toUpperCase();
    },
  },
};
</script>

<template>
  <div>
    <gl-badge icon="error" variant="warning">{{
      s__('AccessTokens|Consider reducing scope')
    }}</gl-badge>

    <div v-for="(scope, index) in scopes" :key="index" class="gl-my-2">
      <div>
        <gl-icon name="check-sm" variant="success" class="gl-mr-2" />
        {{ formatScope(scope.value) }}
      </div>
    </div>
  </div>
</template>
