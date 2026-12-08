<script>
import { MountingPortal } from 'portal-vue';
import { s__, sprintf } from '~/locale';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import SessionDetailsDrawer from 'ee/agent_artifacts/components/session_details_drawer.vue';
import { focusPanel } from 'ee/agent_artifacts/utils';
import { auditEventsHref } from 'ee/ai/governance/utils';
import RevokeUserAccess from '../revoke_access/revoke_user_access.vue';
import AuditEventsPanelView from './audit_events_panel_view.vue';
import GovernanceDrawer from './governance_drawer.vue';
import McpServerPanelView from './mcp_server_panel_view.vue';
import SkillPanelView from './skill_panel_view.vue';
import {
  PANEL_VIEW_AUDIT_EVENTS,
  PANEL_VIEW_MCP_SERVER,
  PANEL_VIEW_SESSION,
  PANEL_VIEW_SKILL,
} from './constants';

export default {
  name: 'GovernanceSidePanel',
  components: {
    AuditEventsPanelView,
    DynamicPanel,
    GovernanceDrawer,
    McpServerPanelView,
    MountingPortal,
    RevokeUserAccess,
    SessionDetailsDrawer,
    SkillPanelView,
  },
  inject: {
    aiGovernanceGaLayout: { default: false },
  },
  props: {
    // Open views, oldest first, as `{ view, props }`. The last one shows, and Back
    // returns to the one before it.
    stack: {
      type: Array,
      required: true,
    },
  },
  emits: ['push', 'back', 'close'],
  data() {
    return {
      selectedEvent: null,
      // Changes when a card opens a new panel, so the list starts over with its filters.
      listKey: 0,
    };
  },
  computed: {
    root() {
      return this.stack[0];
    },
    current() {
      return this.stack[this.stack.length - 1];
    },
    hasList() {
      return this.root.view === PANEL_VIEW_AUDIT_EVENTS;
    },
    isSkillView() {
      return this.root.view === PANEL_VIEW_SKILL;
    },
    isMcpServerView() {
      return this.root.view === PANEL_VIEW_MCP_SERVER;
    },
    showsPanel() {
      return (this.hasList || this.isSkillView || this.isMcpServerView) && !this.isSessionView;
    },
    isSessionView() {
      return this.current.view === PANEL_VIEW_SESSION;
    },
    canGoBack() {
      return this.stack.length > 1;
    },
    // A skill opens its vulnerability in full page, a server the MCP registry tab, and a list
    // the Audit events tab with its filters.
    maximizeUrl() {
      if (this.isSkillView) return this.root.props.href;
      if (this.isMcpServerView) return '?tab=mcp-registry';

      return auditEventsHref(null, this.root.props.filters);
    },
    // The Audit events tab with the same filters, and this session open in its drawer.
    sessionMaximizeUrl() {
      return auditEventsHref(null, {
        ...this.root.props.filters,
        session: this.current.props.session.sessionId,
      });
    },
    // The card names what was clicked; a deep link has no name, so it falls back.
    listTitle() {
      if (this.isSkillView) return this.root.props.title;

      return this.root.props.title || s__('AgentArtifacts|Audit events');
    },
    drawerTitle() {
      if (this.isSessionView) {
        const { sessionId } = this.current.props.session;

        return sessionId
          ? sprintf(s__('AgentArtifacts|Session #%{id}'), { id: sessionId }, false)
          : s__('AgentArtifacts|Session');
      }

      if (this.hasList) return s__('AiGovernance|Audit log');

      return this.root.props.title || '';
    },
    // Names what the card filtered on. A restored deep link has no name, so no subtitle.
    drawerSubtitle() {
      if (this.isSessionView || !this.hasList || !this.root.props.title) return null;

      return sprintf(
        s__('AiGovernance|Filtered to sessions with %{name}'),
        { name: this.root.props.title },
        false,
      );
    },
  },
  watch: {
    root() {
      this.listKey += 1;
      this.returnFocusTo = document.activeElement;
    },
    current() {
      this.selectedEvent = null;
      this.focusCurrent();
    },
  },
  created() {
    // Usually the card row that opened the panel; focus returns there on close.
    this.returnFocusTo = document.activeElement;
  },
  mounted() {
    document.addEventListener('keydown', this.handleKeydown);
    this.focusCurrent();
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this.handleKeydown);
    this.returnFocusTo?.focus?.();
  },
  methods: {
    focusCurrent() {
      this.$nextTick(() => {
        if (this.aiGovernanceGaLayout) {
          this.$refs.drawer?.focus();
        } else if (this.isSessionView) {
          this.$refs.session?.focus();
        } else {
          focusPanel(this.$refs.panel?.$el);
        }
      });
    },
    // In the split panel the session view closes itself on Escape, so this covers the
    // panel's own views. In the drawer it covers every view.
    handleKeydown({ key }) {
      if (
        key !== 'Escape' ||
        (this.isSessionView && !this.aiGovernanceGaLayout) ||
        document.body.classList.contains('modal-open') ||
        document.activeElement?.closest('input, textarea, .gl-new-dropdown')
      ) {
        return;
      }

      this.$emit('close');
    },
    openSession(session) {
      this.$emit('push', { view: PANEL_VIEW_SESSION, props: { session } });
    },
    // In session details, Back first leaves an open audit event, then the session.
    handleSessionBack() {
      if (this.selectedEvent) {
        this.selectedEvent = null;
        return;
      }

      this.$emit('back');
    },
  },
};
</script>

<template>
  <div>
    <governance-drawer
      v-if="aiGovernanceGaLayout"
      ref="drawer"
      :title="drawerTitle"
      :subtitle="drawerSubtitle"
      :show-back="canGoBack"
      @back="$emit('back')"
      @close="$emit('close')"
    >
      <!-- Embedded, the session expands its events in place and leaves the header to the drawer. -->
      <template v-if="isSessionView">
        <revoke-user-access
          :session="current.props.session"
          class="gl-mb-5 gl-flex gl-justify-end"
        />
        <session-details-drawer :active-item="current.props.session" embedded />
      </template>
      <skill-panel-view
        v-else-if="isSkillView"
        :key="`skill-${listKey}`"
        :vulnerability-id="root.props.vulnerabilityId"
      />
      <mcp-server-panel-view
        v-else-if="isMcpServerView"
        :key="root.props.serverId"
        :server-id="root.props.serverId"
      />
      <audit-events-panel-view
        v-else
        :key="listKey"
        :filters="root.props.filters"
        drawer-layout
        @open-session="openSession"
      />
    </governance-drawer>

    <mounting-portal v-else-if="showsPanel" mount-to="#contextual-panel-portal" append>
      <dynamic-panel
        ref="panel"
        :header="listTitle"
        :maximize-url="maximizeUrl"
        data-testid="governance-side-panel"
        @close="$emit('close')"
      >
        <skill-panel-view
          v-if="isSkillView"
          :key="`skill-${listKey}`"
          :vulnerability-id="root.props.vulnerabilityId"
        />
        <mcp-server-panel-view
          v-else-if="isMcpServerView"
          :key="root.props.serverId"
          :server-id="root.props.serverId"
        />
        <audit-events-panel-view
          v-else
          :key="listKey"
          :filters="root.props.filters"
          @open-session="openSession"
        />
      </dynamic-panel>
    </mounting-portal>

    <session-details-drawer
      v-if="isSessionView && !aiGovernanceGaLayout"
      ref="session"
      :active-item="current.props.session"
      :selected-event="selectedEvent"
      :back-label="canGoBack ? __('Back') : null"
      :maximize-url="sessionMaximizeUrl"
      panel-layout
      @close="$emit('close')"
      @select="selectedEvent = $event"
      @back="handleSessionBack"
    >
      <template #actions>
        <revoke-user-access :session="current.props.session" />
      </template>
    </session-details-drawer>
  </div>
</template>
