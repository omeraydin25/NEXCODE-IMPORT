<script>
import { GlButton, GlIcon, GlSprintf } from '@gitlab/ui';
import { DuoAnimatedLoadingText } from '@gitlab/duo-ui';
import { s__, sprintf } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import { i18n } from 'ee/ai/constants';
import {
  getAgentStatusBorderClass,
  getAgentStatusIconVariant,
  getFailureCause,
} from 'ee/ai/duo_agents_platform/utils';
import {
  SESSION_INPUT_REQUIRED_STATUSES,
  SESSION_STATUS_CREATED,
  SESSION_STATUS_RUNNING,
  SESSION_STATUS_FAILED,
  SESSION_STATUS_STOPPED,
  SESSION_STATUS_PAUSED,
  SESSION_STATUS_FINISHED,
  SESSION_STATUS_IDLE,
} from 'ee/ai/duo_agents_platform/constants';

const VIEW_SESSION_LABEL = s__('DuoAgentsPlatform|View session #%{sessionId}');

const NOTE_SESSION_BAR_STATUS_CONFIGS = [
  {
    matches: (status) => status === SESSION_STATUS_FAILED,
    phrase: s__('DuoAgentPlatform|%{agentName} failed'),
  },
  {
    matches: (status) => status === SESSION_STATUS_STOPPED,
    phrase: s__('DuoAgentPlatform|%{agentName} session was canceled'),
  },
  {
    matches: (status) => status === SESSION_STATUS_PAUSED,
    phrase: s__('DuoAgentPlatform|%{agentName} session is paused'),
  },
  {
    matches: (status) => SESSION_INPUT_REQUIRED_STATUSES.has(status),
    phrase: s__('DuoAgentPlatform|%{agentName} needs input'),
  },
];

export default {
  name: 'NoteSessionBar',
  components: { DuoAnimatedLoadingText, GlButton, GlIcon, GlSprintf },
  props: {
    sessionId: {
      type: String,
      required: true,
    },
    status: {
      type: String,
      required: false,
      default: null,
    },
    failureCause: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    hideSessionBar() {
      // Idle: the turn's answer is in the discussion, as a finished session's is.
      return !this.status || [SESSION_STATUS_FINISHED, SESSION_STATUS_IDLE].includes(this.status);
    },
    activeConfig() {
      return NOTE_SESSION_BAR_STATUS_CONFIGS.find(({ matches }) => matches(this.status));
    },
    isCreated() {
      return this.status === SESSION_STATUS_CREATED;
    },
    isFailed() {
      return this.status === SESSION_STATUS_FAILED;
    },
    cause() {
      return getFailureCause({ status: this.status, failureCause: this.failureCause });
    },
    isRunning() {
      return this.status === SESSION_STATUS_RUNNING;
    },
    isAnimated() {
      return this.isCreated || this.isRunning;
    },
    animatedMessages() {
      return this.isCreated ? [s__('DuoAgentPlatform|%{name} is getting started')] : [];
    },
    showStatusIcon() {
      return Boolean(this.activeConfig) && !this.isAnimated;
    },
    barClasses() {
      if (this.isAnimated) return [];

      return ['gl-border-l gl-pl-3', getAgentStatusBorderClass(this.status.toUpperCase())];
    },
    statusIcon() {
      return getAgentStatusIconVariant(this.status.toUpperCase());
    },
    phraseTemplate() {
      return this.activeConfig?.phrase ?? null;
    },
    numericSessionId() {
      return getIdFromGraphQLId(this.sessionId);
    },
    viewSessionLabel() {
      return sprintf(VIEW_SESSION_LABEL, { sessionId: this.numericSessionId });
    },
  },
  methods: {
    openSession() {
      eventHub.$emit(SHOW_SESSION, { id: this.numericSessionId });
    },
  },
  gitlabDuo: i18n.GITLAB_DUO,
};
</script>

<template>
  <div
    v-if="!hideSessionBar"
    class="gl-flex gl-gap-3 gl-py-2 gl-pr-4 gl-leading-20 gl-text-default"
    :class="barClasses"
    data-testid="note-session-bar"
  >
    <gl-button
      v-if="isFailed"
      category="tertiary"
      size="small"
      class="gl-min-w-0 !gl-justify-start !gl-p-0 !gl-text-left hover:!gl-bg-transparent"
      data-testid="note-session-bar-open-session"
      @click="openSession"
    >
      <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
        <gl-icon
          :name="statusIcon.icon"
          :size="12"
          :variant="statusIcon.variant"
          class="gl-shrink-0"
          data-testid="note-session-bar-status-icon"
        />
        <span class="gl-min-w-0 gl-truncate" data-testid="note-session-bar-text">
          <gl-sprintf :message="phraseTemplate">
            <template #agentName>
              <strong>{{ $options.gitlabDuo }}</strong>
            </template>
          </gl-sprintf>
          <template v-if="cause">
            <span aria-hidden="true"> · </span
            ><span data-testid="note-session-bar-cause">{{ cause }}</span>
          </template>
        </span>
        <gl-icon name="chevron-right" :size="12" class="gl-shrink-0" aria-hidden="true" />
        <span class="gl-sr-only">{{ viewSessionLabel }}</span>
      </span>
    </gl-button>
    <template v-else>
      <span v-if="showStatusIcon" class="gl-shrink-0">
        <gl-icon
          :name="statusIcon.icon"
          :size="12"
          :variant="statusIcon.variant"
          class="gl-align-middle"
          data-testid="note-session-bar-status-icon"
        />
      </span>
      <span class="gl-min-w-0" :class="{ 'gl-flex gl-flex-wrap gl-items-center': isAnimated }">
        <duo-animated-loading-text
          v-if="isAnimated"
          class="gl-flex"
          :name="$options.gitlabDuo"
          :messages="animatedMessages"
          data-testid="note-session-bar-animated-text"
        />
        <span v-else data-testid="note-session-bar-text">
          <gl-sprintf v-if="phraseTemplate" :message="phraseTemplate">
            <template #agentName>
              <strong>{{ $options.gitlabDuo }}</strong>
            </template>
          </gl-sprintf>
        </span>
        <span class="gl-ml-2 gl-inline-flex gl-items-center gl-gap-2 gl-whitespace-nowrap">
          <span aria-hidden="true">·</span>
          <gl-button
            variant="link"
            :aria-label="viewSessionLabel"
            data-testid="note-session-bar-view-session"
            @click="openSession"
          >
            {{ s__('DuoAgentsPlatform|View session') }}
          </gl-button>
        </span>
      </span>
    </template>
  </div>
</template>
