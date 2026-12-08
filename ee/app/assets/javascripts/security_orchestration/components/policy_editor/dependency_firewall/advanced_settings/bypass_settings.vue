<script>
import { GlCard } from '@gitlab/ui';
import UsersSelector from '../../scan_result/advanced_settings/policy_exceptions/users_selector.vue';
import TokensSelector from '../../scan_result/advanced_settings/policy_exceptions/tokens_selector.vue';

export default {
  name: 'BypassSettings',
  components: { GlCard, UsersSelector, TokensSelector },
  props: {
    bypassSettings: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  emits: ['changed'],
  computed: {
    selectedUsers() {
      return this.bypassSettings.users || [];
    },
    selectedTokens() {
      return this.bypassSettings.access_tokens || [];
    },
  },
  methods: {
    emitChanges(users, accessTokens) {
      const changes = {};

      if (users.length) changes.users = users;
      if (accessTokens.length) changes.access_tokens = accessTokens;

      this.$emit('changed', 'bypass_settings', changes);
    },
    updateUsers(users) {
      this.emitChanges(users, this.selectedTokens);
    },
    updateTokens(accessTokens) {
      this.emitChanges(this.selectedUsers, accessTokens);
    },
  },
};
</script>

<template>
  <gl-card>
    <template #header>
      <h4 class="gl-m-0 gl-text-base">{{ s__('SecurityOrchestration|Bypass settings') }}</h4>
    </template>

    <users-selector
      :label="s__('SecurityOrchestration|Users')"
      :description="
        s__(
          'SecurityOrchestration|For service accounts that must publish or download internal packages, or for emergency access during an incident.',
        )
      "
      :selected-users="selectedUsers"
      @set-users="updateUsers"
    />
    <tokens-selector
      :label="s__('SecurityOrchestration|Access tokens')"
      :description="
        s__(
          'SecurityOrchestration|A request made with one of these personal access tokens is allowed through.',
        )
      "
      :selected-tokens="selectedTokens"
      @set-access-tokens="updateTokens"
    />
  </gl-card>
</template>
