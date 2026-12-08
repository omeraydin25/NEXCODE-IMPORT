<script>
import { GlAlert, GlButton, GlIcon, GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import TimelineEntryItem from '~/vue_shared/components/notes/timeline_entry_item.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { agentLogo, agentLogoClass } from 'ee/ai/governance/utils';
import { formatEventName, getClientType } from '../utils';
import AuditEventDetailsPanel from './audit_event_details_panel.vue';
import ClientTypeIcon from './client_type_icon.vue';

// Unlike SessionAuditEventsList, a row expands in place instead of opening the event in its own view.
export default {
  name: 'SessionActionsTimeline',
  components: {
    AuditEventDetailsPanel,
    ClientTypeIcon,
    GlAlert,
    GlButton,
    GlIcon,
    GlKeysetPagination,
    GlLoadingIcon,
    TimeAgoTooltip,
    TimelineEntryItem,
  },
  props: {
    activeItem: {
      type: Object,
      required: true,
    },
    events: {
      type: Array,
      required: false,
      default: () => [],
    },
    pageInfo: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasError: {
      type: Boolean,
      required: false,
      default: false,
    },
    flowName: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['next', 'prev'],
  data() {
    return {
      expandedEventIds: [],
    };
  },
  computed: {
    hasEvents() {
      return this.events.length > 0;
    },
    clientType() {
      return getClientType(this.activeItem);
    },
    clientTypeLogo() {
      return agentLogo(this.activeItem.agentType);
    },
    clientTypeLogoClass() {
      return agentLogoClass(this.activeItem.agentType);
    },
  },
  created() {
    this.idPrefix = uniqueId('session-action-');
  },
  methods: {
    formatEventName,
    isExpanded(event) {
      return this.expandedEventIds.includes(event.id);
    },
    detailsId(index) {
      return `${this.idPrefix}-${index}`;
    },
    toggle(event) {
      if (this.isExpanded(event)) {
        this.expandedEventIds = this.expandedEventIds.filter((id) => id !== event.id);
        return;
      }

      this.expandedEventIds = [...this.expandedEventIds, event.id];
    },
  },
};
</script>

<template>
  <div data-testid="session-actions-timeline">
    <gl-alert v-if="hasError" variant="danger" :dismissible="false">
      {{ s__('AgentArtifacts|Failed to load audit events.') }}
    </gl-alert>

    <gl-loading-icon v-else-if="isLoading" size="md" class="gl-my-4" />

    <template v-else>
      <div v-if="hasEvents" class="issuable-discussion" data-testid="audit-events-timeline">
        <ul class="notes main-notes-list timeline">
          <timeline-entry-item
            v-for="(event, index) in events"
            :key="event.id"
            class="note note-wrapper note-comment"
          >
            <div
              class="system-note-dot gl-float-left gl-ml-4 gl-mt-5 gl-h-3 gl-w-3 gl-rounded-full gl-border-2 gl-border-solid gl-border-subtle"
            ></div>
            <div
              class="gl-ml-8 gl-rounded-lg gl-border-1 gl-border-solid"
              :class="isExpanded(event) ? 'gl-border-section' : 'gl-border-transparent'"
            >
              <button
                type="button"
                class="gl-flex gl-w-full gl-items-center gl-gap-3 gl-rounded-lg gl-border-0 gl-bg-transparent gl-px-3 gl-py-2 gl-text-left hover:gl-bg-subtle focus-visible:gl-focus"
                :aria-expanded="isExpanded(event) ? 'true' : 'false'"
                :aria-controls="isExpanded(event) ? detailsId(index) : null"
                data-testid="audit-event-row"
                @click="toggle(event)"
              >
                <span class="gl-min-w-0 gl-grow">
                  <span class="gl-block gl-font-bold gl-text-strong" data-testid="event-name">{{
                    formatEventName(event.eventName)
                  }}</span>
                  <span class="gl-mt-1 gl-flex gl-flex-wrap gl-items-center gl-gap-2 gl-text-sm">
                    <client-type-icon
                      :client-type="clientType"
                      :logo="clientTypeLogo"
                      :logo-class="clientTypeLogoClass"
                    />
                    <span class="gl-font-bold" data-testid="event-agent">{{
                      clientType.name
                    }}</span>
                    <time-ago-tooltip
                      v-if="event.createdAt"
                      :time="event.createdAt"
                      class="gl-text-subtle"
                    />
                  </span>
                </span>
                <gl-icon
                  :name="isExpanded(event) ? 'chevron-down' : 'chevron-right'"
                  variant="subtle"
                  class="gl-shrink-0"
                />
              </button>

              <div
                v-if="isExpanded(event)"
                :id="detailsId(index)"
                class="gl-border-t gl-rounded-b-lg gl-border-t-section gl-bg-subtle gl-p-3"
                data-testid="audit-event-expanded"
              >
                <audit-event-details-panel
                  :event="event"
                  :flow-name="flowName"
                  :session-id="activeItem.sessionId"
                  :source="activeItem.source"
                  :project-full-path="activeItem.project?.fullPath"
                  inline
                >
                  <template v-if="activeItem.downloadPath" #download-action>
                    <gl-button
                      icon="download"
                      size="small"
                      :href="activeItem.downloadPath"
                      data-testid="download-audit-artifact-button"
                    >
                      {{ s__('AgentArtifacts|Download Session Artifacts') }}
                    </gl-button>
                  </template>
                </audit-event-details-panel>
              </div>
            </div>
          </timeline-entry-item>
        </ul>
      </div>

      <div v-else class="gl-py-4 gl-text-center gl-text-subtle" data-testid="empty-state">
        {{ s__('AgentArtifacts|No audit events found.') }}
      </div>

      <div
        v-if="pageInfo.hasNextPage || pageInfo.hasPreviousPage"
        class="gl-mt-4 gl-flex gl-justify-center"
      >
        <gl-keyset-pagination
          v-bind="pageInfo"
          @prev="$emit('prev', $event)"
          @next="$emit('next', $event)"
        />
      </div>
    </template>
  </div>
</template>
