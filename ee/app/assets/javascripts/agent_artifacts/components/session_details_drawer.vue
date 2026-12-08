<script>
import { GlButton, GlButtonGroup, GlTooltipDirective } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import { s__ } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';
import { formatSessionSource } from 'ee/ai/governance/utils';
import getProjectSessionAuditEventsQuery from '../graphql/queries/get_project_session_audit_events.query.graphql';
import getGroupSessionAuditEventsQuery from '../graphql/queries/get_group_session_audit_events.query.graphql';
import getProjectAiGovernanceSessionAuditEventsQuery from '../graphql/queries/get_project_ai_governance_session_audit_events.query.graphql';
import getGroupAiGovernanceSessionAuditEventsQuery from '../graphql/queries/get_group_ai_governance_session_audit_events.query.graphql';
import getProjectAiGovernanceSessionLinksQuery from '../graphql/queries/get_project_ai_governance_session_links.query.graphql';
import getGroupAiGovernanceSessionLinksQuery from '../graphql/queries/get_group_ai_governance_session_links.query.graphql';
import { focusPanel, groupSessionLinks } from '../utils';
import SessionDetailsBody from './session_details_body.vue';
import SessionDetailsCards from './session_details_cards.vue';
import AuditEventDetailsPanel from './audit_event_details_panel.vue';

const DEFAULT_PAGE_SIZE = 20;

export default {
  name: 'SessionDetailsDrawer',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    DynamicPanel,
    GlButton,
    GlButtonGroup,
    MountingPortal,
    SessionDetailsBody,
    SessionDetailsCards,
    AuditEventDetailsPanel,
  },
  mixins: [glFeatureFlagsMixin(), glSlotsMixin],
  inject: {
    groupFullPath: { default: null },
    projectFullPath: { default: null },
  },
  props: {
    activeItem: {
      type: Object,
      required: true,
    },
    selectedEvent: {
      type: Object,
      required: false,
      default: null,
    },
    // Names the panel this one replaced, such as the dashboard's Audit events side
    // panel. When set, the session view shows a back button to it.
    backLabel: {
      type: String,
      required: false,
      default: null,
    },
    // "Open in full page" target, when the session is shown somewhere other than the Audit events tab.
    maximizeUrl: {
      type: String,
      required: false,
      default: null,
    },
    panelLayout: {
      type: Boolean,
      required: false,
      default: false,
    },
    // Renders only the session, as cards, inside a parent drawer that owns the title, Back,
    // close and Escape. Events expand in place, so selectedEvent and the header props are unused.
    embedded: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['close', 'select', 'back'],
  apollo: {
    auditEvents: {
      query() {
        if (this.sessionsApiEnabled) {
          return this.isProjectMode
            ? getProjectAiGovernanceSessionAuditEventsQuery
            : getGroupAiGovernanceSessionAuditEventsQuery;
        }

        return this.isProjectMode
          ? getProjectSessionAuditEventsQuery
          : getGroupSessionAuditEventsQuery;
      },
      variables() {
        const paging = {
          ...(this.sessionsApiEnabled ? { id: this.sessionId } : { workflowId: this.sessionId }),
          after: this.after,
          before: this.before,
          first: this.before ? null : DEFAULT_PAGE_SIZE,
          last: this.before ? DEFAULT_PAGE_SIZE : null,
        };

        if (this.isProjectMode) {
          return { projectFullPath: this.projectFullPath, ...paging };
        }

        return { groupFullPath: this.groupFullPath, ...paging };
      },
      // Without `id`, aiGovernanceSessions returns every session and
      // `auditEvents` fails after the first, so never run the query without it.
      skip() {
        return (
          !this.sessionId || (this.isProjectMode ? !this.projectFullPath : !this.groupFullPath)
        );
      },
      update(data) {
        const parent = data.project ?? data.group;
        const container = parent?.aiGovernanceSessions ?? parent?.duoWorkflowSessionArtifacts;
        this.hasError = Boolean(container) && container.nodes.length === 0;
        return container?.nodes[0]?.auditEvents;
      },
      result() {
        if (!this.isFetchingBoundary) {
          return;
        }

        this.isFetchingBoundary = false;

        const targetEvent =
          this.pendingBoundaryDirection === 'next'
            ? this.events[0]
            : this.events[this.events.length - 1];

        if (targetEvent) {
          this.$emit('select', targetEvent);
        }

        this.pendingBoundaryDirection = null;
      },
      error() {
        this.hasError = true;
        this.isFetchingBoundary = false;
        this.pendingBoundaryDirection = null;
      },
    },
    // Kept out of the paged audit events query so paging doesn't refetch the links.
    sessionLinks: {
      query() {
        return this.isProjectMode
          ? getProjectAiGovernanceSessionLinksQuery
          : getGroupAiGovernanceSessionLinksQuery;
      },
      variables() {
        if (this.isProjectMode) {
          return { projectFullPath: this.projectFullPath, id: this.sessionId };
        }

        return { groupFullPath: this.groupFullPath, id: this.sessionId };
      },
      skip() {
        return (
          !this.sessionsApiEnabled ||
          !this.sessionId ||
          (this.isProjectMode ? !this.projectFullPath : !this.groupFullPath)
        );
      },
      update(data) {
        const parent = data.project ?? data.group;
        const session = parent?.aiGovernanceSessions?.nodes[0];
        return session ? groupSessionLinks(session) : null;
      },
      // Audit events are the main content, so a failure only hides the links.
      error(error) {
        this.sessionLinks = null;
        Sentry.captureException(error);
      },
    },
  },
  data() {
    return {
      auditEvents: null,
      sessionLinks: null,
      after: null,
      before: null,
      hasError: false,
      isFetchingBoundary: false,
      pendingBoundaryDirection: null,
    };
  },
  computed: {
    sessionId() {
      return this.activeItem?.id;
    },
    isProjectMode() {
      return Boolean(this.projectFullPath);
    },
    sessionsApiEnabled() {
      return Boolean(this.glFeatures.aiGovernanceSessionsApi);
    },
    // Raw flow type, as audit event targets name it, or the source for
    // external sessions without one.
    targetFlowName() {
      return this.activeItem.flowType || formatSessionSource(this.activeItem) || '';
    },
    isLoading() {
      return this.$apollo.queries.auditEvents.loading;
    },
    isLoadingLinks() {
      return this.$apollo.queries.sessionLinks.loading;
    },
    // Smart queries keep the previous result while refetching, so hide it until the new session loads.
    visibleSessionLinks() {
      return this.isLoadingLinks ? null : this.sessionLinks;
    },
    events() {
      return this.auditEvents?.nodes || [];
    },
    pageInfo() {
      return this.auditEvents?.pageInfo || {};
    },
    selectedIndex() {
      if (!this.selectedEvent) {
        return -1;
      }

      return this.events.findIndex((event) => event.id === this.selectedEvent.id);
    },
    hasPrevEvent() {
      if (this.isFetchingBoundary) {
        return false;
      }

      if (this.selectedIndex > 0) {
        return true;
      }

      return this.selectedIndex === 0 && Boolean(this.pageInfo.hasPreviousPage);
    },
    hasNextEvent() {
      if (this.isFetchingBoundary) {
        return false;
      }

      if (this.selectedIndex === -1) {
        return false;
      }

      if (this.selectedIndex < this.events.length - 1) {
        return true;
      }

      return Boolean(this.pageInfo.hasNextPage);
    },
  },
  watch: {
    // Ensure cursors, in-flight boundary state, and the error flag reset when
    // session changes. Without the hasError reset, the error alert from a
    // failed or not-found session outranks the loading state in the list
    // template and stays visible while the next session's query is in flight.
    sessionId() {
      this.after = null;
      this.before = null;
      this.hasError = false;
      this.isFetchingBoundary = false;
      this.pendingBoundaryDirection = null;
    },
  },
  mounted() {
    if (!this.embedded) {
      document.addEventListener('keydown', this.closeOnEscape);
    }
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this.closeOnEscape);
  },
  methods: {
    // Lets a parent move focus into the panel, as the dashboard side panel does when it opens a session.
    // eslint-disable-next-line vue/no-unused-properties -- called via $refs by governance_side_panel.vue
    focus() {
      focusPanel(this.$refs.panel?.$el);
    },
    handleClose() {
      this.$emit('close');
    },
    // A modal over the panel closes on its own Escape.
    closeOnEscape({ key }) {
      if (key === 'Escape' && !document.body.classList.contains('modal-open')) {
        this.handleClose();
      }
    },
    handleNext(endCursor) {
      this.after = endCursor;
      this.before = null;
    },
    handlePrev(startCursor) {
      this.before = startCursor;
      this.after = null;
    },
    goToPrevious() {
      if (!this.hasPrevEvent) {
        return;
      }

      if (this.selectedIndex > 0) {
        this.$emit('select', this.events[this.selectedIndex - 1]);
        return;
      }

      this.isFetchingBoundary = true;
      this.pendingBoundaryDirection = 'prev';
      this.handlePrev(this.pageInfo.startCursor);
    },
    goToNext() {
      if (!this.hasNextEvent) {
        return;
      }

      if (this.selectedIndex < this.events.length - 1) {
        this.$emit('select', this.events[this.selectedIndex + 1]);
        return;
      }

      this.isFetchingBoundary = true;
      this.pendingBoundaryDirection = 'next';
      this.handleNext(this.pageInfo.endCursor);
    },
  },
  i18n: {
    previousEvent: s__('AgentArtifacts|Previous event'),
    nextEvent: s__('AgentArtifacts|Next event'),
  },
};
</script>

<template>
  <session-details-cards
    v-if="embedded"
    :active-item="activeItem"
    :session-id="sessionId"
    :events="events"
    :page-info="pageInfo"
    :is-loading="isLoading"
    :has-error="hasError"
    :links="visibleSessionLinks"
    :flow-name="targetFlowName"
    @next="handleNext"
    @prev="handlePrev"
  />
  <mounting-portal v-else mount-to="#contextual-panel-portal" append>
    <dynamic-panel
      ref="panel"
      :maximize-url="maximizeUrl"
      data-testid="session-details-drawer"
      @close="handleClose"
    >
      <template v-if="selectedEvent || backLabel" #header>
        <div class="gl-flex gl-items-center gl-gap-3">
          <gl-button
            v-if="selectedEvent"
            variant="link"
            icon="arrow-left"
            data-testid="audit-event-back-button"
            @click="$emit('back')"
          >
            {{ s__('AgentArtifacts|Audit events') }}
          </gl-button>
          <gl-button
            v-else
            variant="link"
            icon="arrow-left"
            data-testid="session-back-button"
            @click="$emit('back')"
          >
            {{ backLabel }}
          </gl-button>
          <div v-if="selectedEvent" class="gl-border-l gl-h-6 gl-border-l-section gl-pl-3">
            <gl-button-group>
              <gl-button
                v-gl-tooltip.bottom
                icon="chevron-left"
                size="small"
                :disabled="!hasPrevEvent"
                :aria-label="$options.i18n.previousEvent"
                :title="$options.i18n.previousEvent"
                data-testid="audit-event-prev-button"
                @click="goToPrevious"
              />
              <gl-button
                v-gl-tooltip.bottom
                icon="chevron-right"
                size="small"
                :disabled="!hasNextEvent"
                :aria-label="$options.i18n.nextEvent"
                :title="$options.i18n.nextEvent"
                data-testid="audit-event-next-button"
                @click="goToNext"
              />
            </gl-button-group>
          </div>
        </div>
      </template>

      <audit-event-details-panel
        v-if="selectedEvent"
        :event="selectedEvent"
        :flow-name="targetFlowName"
        :session-id="activeItem.sessionId"
        :source="activeItem.source"
        :project-full-path="activeItem.project?.fullPath"
      >
        <template v-if="activeItem.downloadPath" #download-action>
          <gl-button
            icon="download"
            :href="activeItem.downloadPath"
            data-testid="download-audit-artifact-button"
          >
            {{ s__('AgentArtifacts|Download Session Artifacts') }}
          </gl-button>
        </template>
      </audit-event-details-panel>
      <session-details-body
        v-else
        :active-item="activeItem"
        :session-id="sessionId"
        :events="events"
        :page-info="pageInfo"
        :is-loading="isLoading"
        :has-error="hasError"
        :links="visibleSessionLinks"
        :panel-layout="panelLayout"
        @select="$emit('select', $event)"
        @next="handleNext"
        @prev="handlePrev"
      >
        <template v-if="glSlots().actions" #actions><slot name="actions" /></template>
      </session-details-body>
    </dynamic-panel>
  </mounting-portal>
</template>
