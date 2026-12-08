<script>
import { GlButton } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { formatEventName, violationPath } from '../utils';
import SummarySection from './summary_section.vue';
import DetailsSection from './details_section.vue';

// The backend does not expose entity/target as stored columns, so the target
// facts are reconstructed client-side from the session. GitLab Duo events
// target the workflow; external agent events target the governance session.
const WORKFLOW_TARGET_TYPE = 'Ai::DuoWorkflows::Workflow';
const SESSION_TARGET_TYPE = 'Ai::Governance::Session';
const GITLAB_DUO_SOURCE = 'GITLAB_DUO';

export default {
  name: 'AuditEventDetailsPanel',
  components: {
    GlButton,
    SummarySection,
    DetailsSection,
  },
  props: {
    event: {
      type: Object,
      required: true,
    },
    flowName: {
      type: String,
      required: false,
      default: '',
    },
    sessionId: {
      type: String,
      required: false,
      default: '',
    },
    // Unset when the sessions API flag is off, where every session is GitLab Duo.
    source: {
      type: String,
      required: false,
      default: null,
    },
    // Shown under the event's row in the session's Actions list, which already names the event.
    inline: {
      type: Boolean,
      required: false,
      default: false,
    },
    // The session's project, where a violation event's compliance violation lives.
    projectFullPath: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    targetType() {
      return !this.source || this.source === GITLAB_DUO_SOURCE
        ? WORKFLOW_TARGET_TYPE
        : SESSION_TARGET_TYPE;
    },
    targetDetails() {
      if (!this.flowName || !this.sessionId) {
        return '';
      }

      return sprintf(s__('AgentArtifacts|%{flowName} session %{sessionId}'), {
        flowName: this.flowName,
        sessionId: this.sessionId,
      });
    },
    detailsData() {
      return this.event.details || {};
    },
    sectionSpacing() {
      return this.inline ? 'gl-mt-3' : 'gl-mt-6';
    },
    violationPath() {
      return violationPath(this.event, this.projectFullPath);
    },
  },
  methods: {
    formatEventName,
  },
};
</script>

<template>
  <div data-testid="audit-event-details-panel">
    <div
      class="gl-flex gl-items-center gl-gap-3"
      :class="inline ? 'gl-justify-end' : 'gl-mt-6 gl-justify-between'"
    >
      <h4 v-if="!inline" class="gl-m-0" data-testid="audit-event-title">
        {{ formatEventName(event.eventName) }}
      </h4>
      <div class="gl-flex gl-flex-wrap gl-gap-3">
        <gl-button
          v-if="violationPath"
          :size="inline ? 'small' : 'medium'"
          :href="violationPath"
          data-testid="view-violation-button"
        >
          {{ s__('AgentArtifacts|View violation') }}
        </gl-button>
        <slot name="download-action"></slot>
      </div>
    </div>

    <summary-section
      :event="event"
      :target-type="targetType"
      :target-details="targetDetails"
      :class="sectionSpacing"
    />

    <details-section :details="detailsData" :class="sectionSpacing" />
  </div>
</template>
