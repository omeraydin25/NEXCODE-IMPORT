<script>
import { getDefaultRouteForTab } from 'ee/ai/duo_agents_platform/router/utils';
import { safeRouterPush } from 'ee/ai/duo_agents_platform/utils/router_utils';
import { setAgenticMode } from 'ee/ai/utils';
import RouterViewWithSlot from '~/vue_shared/spa/components/router_view_with_slot';

// Fresh session per mount: the 'new' route resets the state manager, which redirects to show.
export default {
  name: 'DuoHomeChatSurface',
  components: {
    RouterViewWithSlot,
  },
  async mounted() {
    const routeName = getDefaultRouteForTab('new', true);
    // safeRouterPush re-throws real navigation failures; there is no error UI here.
    await safeRouterPush(
      this.$router,
      { name: routeName },
      { component: 'DuoHomeChatSurface' },
    ).catch(() => {});
  },
  methods: {
    onChangeAgenticMode(agenticMode) {
      setAgenticMode({ agenticMode, saveCookie: true });
    },
  },
};
</script>

<template>
  <div
    class="gl-relative gl-flex gl-h-full gl-min-h-0 gl-grow gl-flex-col"
    data-testid="duo-home-chat-surface"
  >
    <router-view-with-slot #default="{ Component }">
      <component :is="Component" class="gl-h-full" @change-agentic-mode="onChangeAgenticMode" />
    </router-view-with-slot>
  </div>
</template>
