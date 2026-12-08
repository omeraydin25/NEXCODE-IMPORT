<script>
import { mapActions, mapState } from 'pinia';
import ExtendedDrawer from '~/vue_shared/components/extended_drawer.vue';
import AgentSessionInbox from 'ee/ai/duo_agents_platform/panel/agent_session_inbox.vue';
import DuoAgentsPlatformShow from 'ee/ai/duo_agents_platform/pages/show/duo_agents_platform_show.vue';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTS_PLATFORM_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';
import { useSessionsDrawer } from '../stores/drawer';

// Above the super sidebar so the expanded drawer covers the page chrome
// (whats_new precedent, app/assets/javascripts/whats_new/components/app.vue).
const DRAWER_Z_INDEX = 700;

// The chrome publishes its topbar height on html.with-top-bar (0 on chromeless
// pages). getContentWrapperHeight() reads an offsetTop the panels layout
// re-bases to 0, which would draw the drawer over the topbar.
const DRAWER_HEADER_HEIGHT = 'var(--top-bar-height, 0px)';

export default {
  name: 'SessionsDrawerApp',
  components: {
    AgentSessionInbox,
    DuoAgentsPlatformShow,
    ExtendedDrawer,
  },
  provide() {
    return {
      // The secondary area is wide enough for the session page layout (title,
      // header, right rail); the side panel variant moves the title out to a
      // panel header this drawer does not have.
      isSidePanelView: false,
      // Lists the page's project first in the Project filter, as the panel does.
      currentProjectId: getChatPanelConfig()?.defaultProps?.projectId || '',
    };
  },
  DRAWER_Z_INDEX,
  DRAWER_HEADER_HEIGHT,
  computed: {
    ...mapState(useSessionsDrawer, ['open', 'expanded']),
    selectedSessionId() {
      return this.$route.name === AGENTS_PLATFORM_SHOW_ROUTE ? this.$route.params.id : null;
    },
  },
  watch: {
    selectedSessionId(id) {
      if (id) this.expand();
    },
  },
  mounted() {
    this.openDrawer();
  },
  methods: {
    ...mapActions(useSessionsDrawer, ['openDrawer', 'closeDrawer', 'expand', 'collapse']),
    // Collapsing hides the session, so it drops the selection too: otherwise a
    // click on the same row pushes the current route and nothing re-expands.
    onCollapse() {
      this.collapse();
      this.clearSelection();
    },
    onClose() {
      this.closeDrawer();
      this.clearSelection();
    },
    clearSelection() {
      if (this.selectedSessionId) {
        this.$router.push({ name: AGENTS_PLATFORM_INDEX_ROUTE });
      }
    },
  },
};
</script>

<template>
  <extended-drawer
    :open="open"
    :title="__('Sessions')"
    :expanded="expanded"
    :header-height="$options.DRAWER_HEADER_HEIGHT"
    :z-index="$options.DRAWER_Z_INDEX"
    :secondary-visible="Boolean(selectedSessionId)"
    :secondary-label="s__('DuoAgentPlatform|Session details')"
    header-sticky
    @expand="expand"
    @collapse="onCollapse"
    @close="onClose"
  >
    <!-- Body-mounted, so outside the page's panel container: the inbox's
         filtered search lays out on @sm/panel queries. -->
    <div class="gl-@container/panel">
      <agent-session-inbox />
    </div>

    <template #secondary>
      <duo-agents-platform-show
        v-if="selectedSessionId"
        :key="selectedSessionId"
        data-testid="sessions-drawer-session"
      />
    </template>
  </extended-drawer>
</template>
