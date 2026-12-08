<script>
import {
  GlButton,
  GlIcon,
  GlLink,
  GlPopover,
  GlSprintf,
  GlTooltipDirective as GlTooltip,
  GlTruncate,
} from '@gitlab/ui';
import { isAgentSessionAction } from '~/ai/agents_utils';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { isModifierKey } from '~/lib/utils/common_utils';
import { s__, sprintf } from '~/locale';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import duoChatAvailableQuery from '../../graphql/duo_chat_available.query.graphql';
import {
  AGENT_ACTOR_LINE_PART_AUTHOR,
  AGENT_ACTOR_LINE_PART_SESSION,
  AGENT_AUTHOR_TRIGGER_MESSAGES,
  AGENT_SESSION_LINK_TRIGGER_LABELS,
  SESSION_ACTION_DEACTIVATED_USER_MESSAGES,
  SESSION_ACTION_DELETED_USER_MESSAGES,
  SESSION_ACTION_MESSAGES,
  SESSION_ACTION_ON_BEHALF_MESSAGES,
  SESSION_ACTION_PLAIN_MESSAGES,
  SESSION_TRIGGER_SOURCE_FLOW,
  SESSION_TRIGGER_SOURCE_HUMAN,
  SESSION_TRIGGER_SOURCE_SCHEDULED,
  SESSION_TRIGGER_SOURCE_SYSTEM,
  SESSION_TRIGGER_SOURCE_VERIFICATION,
  USER_STATE_DEACTIVATED,
} from './constants';

const AGENT_NAME_ONLY_MESSAGE = '%{agentName}';

export default {
  name: 'AgentActorLine',
  components: {
    GlButton,
    GlIcon,
    GlLink,
    GlPopover,
    GlSprintf,
    GlTruncate,
  },
  directives: {
    GlTooltip,
  },
  props: {
    agentName: {
      type: String,
      required: false,
      default: '',
    },
    sessionId: {
      type: [String, Number],
      required: true,
    },
    canViewSession: {
      type: Boolean,
      required: true,
    },
    agentCatalogPath: {
      type: String,
      required: false,
      default: '',
    },
    user: {
      type: Object,
      required: false,
      default: null,
    },
    triggerSource: {
      type: String,
      required: false,
      default: '',
    },
    withAgentName: {
      type: Boolean,
      required: false,
      default: false,
    },
    boldAgentName: {
      type: Boolean,
      required: false,
      default: false,
    },
    withInitiator: {
      type: Boolean,
      required: false,
      default: true,
    },
    part: {
      type: String,
      required: false,
      default: '',
      validator: (value) =>
        ['', AGENT_ACTOR_LINE_PART_AUTHOR, AGENT_ACTOR_LINE_PART_SESSION].includes(value),
    },
    sessionWebPath: {
      type: String,
      required: false,
      default: '',
    },
    sessionAction: {
      type: String,
      required: false,
      default: '',
    },
    sessionFailureReason: {
      type: String,
      required: false,
      default: '',
    },
  },
  data() {
    return {
      duoChatAvailable: false,
    };
  },
  apollo: {
    duoChatAvailable: {
      query: duoChatAvailableQuery,
      skip() {
        return this.isAuthorPart;
      },
      update(data) {
        return data?.currentUser?.duoChatAvailable ?? false;
      },
      error() {
        this.duoChatAvailable = false;
      },
    },
  },
  computed: {
    isAuthorPart() {
      return this.part === AGENT_ACTOR_LINE_PART_AUTHOR;
    },
    showSessionLink() {
      return (
        this.part === AGENT_ACTOR_LINE_PART_SESSION &&
        this.canViewSession &&
        Boolean(this.sessionWebPath)
      );
    },
    numericSessionId() {
      return getIdFromGraphQLId(this.sessionId);
    },
    attributesToPerson() {
      return this.withInitiator && this.triggerSource === SESSION_TRIGGER_SOURCE_HUMAN;
    },
    initiatorIsDeleted() {
      return !this.user?.username;
    },
    initiatorIsDeactivated() {
      return this.user?.state === USER_STATE_DEACTIVATED;
    },
    authorMessage() {
      if (this.attributesToPerson) {
        if (this.initiatorIsDeleted) {
          return s__('DuoAgentPlatform|%{agentName} on behalf of a deleted user');
        }

        return this.initiatorIsDeactivated
          ? s__('DuoAgentPlatform|%{agentName} on behalf of a deactivated user')
          : s__('DuoAgentPlatform|%{agentName} on behalf of %{initiatorName}');
      }

      return AGENT_AUTHOR_TRIGGER_MESSAGES[this.triggerSource] ?? AGENT_NAME_ONLY_MESSAGE;
    },
    authorVariants() {
      const full = {
        message: this.authorMessage,
        testId: 'author-full',
        class: '@md/panel:gl-flex @md/panel:gl-min-w-0 @md/panel:gl-gap-2',
      };

      if (this.authorMessage === AGENT_NAME_ONLY_MESSAGE) return [full];

      return [
        { ...full, class: `gl-hidden @sm/panel:gl-inline ${full.class}` },
        {
          message: AGENT_NAME_ONLY_MESSAGE,
          testId: 'author-compact',
          class: '@sm/panel:gl-hidden',
        },
      ];
    },
    sessionLinkLabel() {
      const { agentName } = this;

      if (this.attributesToPerson && this.initiatorIsDeleted) {
        return sprintf(
          s__('DuoAgentPlatform|Session by %{agentName} on behalf of a deleted user'),
          { agentName },
          false,
        );
      }

      if (this.attributesToPerson && this.initiatorIsDeactivated) {
        return sprintf(
          s__('DuoAgentPlatform|Session by %{agentName} on behalf of a deactivated user'),
          { agentName },
          false,
        );
      }

      if (this.attributesToPerson) {
        return sprintf(
          s__('DuoAgentPlatform|Session by %{agentName} on behalf of %{initiatorName}'),
          { agentName, initiatorName: `@${this.user.username}` },
          false,
        );
      }

      const label =
        AGENT_SESSION_LINK_TRIGGER_LABELS[this.triggerSource] ??
        s__('DuoAgentPlatform|Session by %{agentName}');

      return sprintf(label, { agentName }, false);
    },
    canOpenSession() {
      return this.canViewSession && this.duoChatAvailable;
    },
    checkingSessionAccess() {
      return this.canViewSession && this.$apollo.queries.duoChatAvailable.loading;
    },
    unavailableSessionMessage() {
      return this.canViewSession
        ? s__('DuoAgentPlatform|GitLab Duo Agent Platform is not available.')
        : s__('DuoAgentPlatform|You do not have access to this session.');
    },
    initiatorUserPopoverAttributes() {
      if (!this.user?.id) return {};

      return {
        class: 'js-user-link',
        'data-user-id': getIdFromGraphQLId(this.user.id),
        'data-username': this.user.username,
      };
    },
    showUser() {
      return this.triggerSource === SESSION_TRIGGER_SOURCE_HUMAN && Boolean(this.user?.username);
    },
    sessionActionKey() {
      if (!this.withAgentName || !isAgentSessionAction(this.sessionAction)) return null;
      if (this.sessionAction === 'failed' && this.sessionFailureReason) return 'failedWithReason';

      return this.sessionAction;
    },
    sessionActionMessage() {
      const key = this.sessionActionKey;
      if (!key) return null;

      if (SESSION_ACTION_MESSAGES[this.triggerSource]) {
        return SESSION_ACTION_MESSAGES[this.triggerSource][key];
      }

      if (this.triggerSource !== SESSION_TRIGGER_SOURCE_HUMAN) {
        return SESSION_ACTION_PLAIN_MESSAGES[key];
      }

      if (this.initiatorIsDeleted) return SESSION_ACTION_DELETED_USER_MESSAGES[key];
      if (this.initiatorIsDeactivated) return SESSION_ACTION_DEACTIVATED_USER_MESSAGES[key];

      return SESSION_ACTION_ON_BEHALF_MESSAGES[key];
    },
    triggerSourceMessage() {
      const messages = this.withAgentName
        ? {
            [SESSION_TRIGGER_SOURCE_SCHEDULED]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} triggered by a schedule',
            ),
            [SESSION_TRIGGER_SOURCE_FLOW]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} triggered by another session',
            ),
            [SESSION_TRIGGER_SOURCE_VERIFICATION]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} triggered by a verification check',
            ),
            [SESSION_TRIGGER_SOURCE_SYSTEM]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} triggered by GitLab',
            ),
          }
        : {
            [SESSION_TRIGGER_SOURCE_SCHEDULED]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} triggered by a schedule',
            ),
            [SESSION_TRIGGER_SOURCE_FLOW]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} triggered by another session',
            ),
            [SESSION_TRIGGER_SOURCE_VERIFICATION]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} triggered by a verification check',
            ),
            [SESSION_TRIGGER_SOURCE_SYSTEM]: s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} triggered by GitLab',
            ),
          };

      return messages[this.triggerSource] ?? null;
    },
    message() {
      if (this.sessionActionMessage) return this.sessionActionMessage;
      if (this.triggerSourceMessage) return this.triggerSourceMessage;

      if (this.showUser) {
        return this.withAgentName
          ? s__(
              'DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName} on behalf of %{initiatorName}',
            )
          : s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} on behalf of %{initiatorName}');
      }

      return this.sessionOnlyMessage;
    },
    sessionOnlyMessage() {
      return this.withAgentName
        ? s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd} by %{agentName}')
        : s__('DuoAgentPlatform|%{linkStart}Session%{linkEnd}');
    },
    displayedMessage() {
      return this.withInitiator ? this.message : this.sessionOnlyMessage;
    },
    fullLineTooltip() {
      return {
        title: sprintf(
          this.message,
          {
            linkStart: '',
            linkEnd: '',
            agentName: this.agentName,
            initiatorName: this.user?.username && `@${this.user.username}`,
            reason: this.sessionFailureReason,
          },
          false,
        ),
        disabled: this.displayedMessage === this.message,
      };
    },
  },
  methods: {
    openSession() {
      eventHub.$emit(SHOW_SESSION, { id: this.numericSessionId });
    },
    onSessionLinkClick(event) {
      if (!this.duoChatAvailable || isModifierKey(event)) return;

      event.preventDefault();
      this.openSession();
    },
  },
};
</script>

<template>
  <span v-if="isAuthorPart" class="gl-mr-2 @md/panel:gl-flex @md/panel:gl-min-w-0">
    <span
      v-for="variant in authorVariants"
      :key="variant.testId"
      :class="variant.class"
      :data-testid="variant.testId"
    >
      <gl-sprintf :message="variant.message">
        <template #agentName>
          <gl-link
            v-if="agentCatalogPath"
            :href="agentCatalogPath"
            class="gl-group gl-min-w-0 gl-font-bold !gl-text-default"
            data-testid="agent-link"
            ><gl-truncate :text="agentName" with-tooltip class="group-hover:gl-underline"
          /></gl-link>
          <span v-else class="gl-min-w-0 gl-font-bold gl-text-default" data-testid="agent-name"
            ><gl-truncate :text="agentName" with-tooltip
          /></span>
        </template>

        <template #initiatorName>
          <gl-link
            v-if="user.webPath"
            v-bind="initiatorUserPopoverAttributes"
            :href="user.webPath"
            variant="meta"
            data-testid="initiator-link"
            >@{{ user.username }}</gl-link
          >
          <span v-else data-testid="initiator-name">@{{ user.username }}</span>
        </template>
      </gl-sprintf>
    </span>
  </span>
  <span v-else-if="showSessionLink" class="gl-whitespace-nowrap">
    <span aria-hidden="true">&middot;</span>
    <gl-link
      :href="sessionWebPath"
      :aria-label="sessionLinkLabel"
      variant="meta"
      data-testid="session-link"
      @click="onSessionLinkClick"
    >
      <gl-icon name="session-ai" class="gl-align-text-bottom" />
      {{ s__('DuoAgentPlatform|Session') }}
    </gl-link>
  </span>
  <span v-else-if="!part" v-gl-tooltip.bottom="fullLineTooltip" class="gl-text-subtle">
    <gl-sprintf :message="displayedMessage">
      <template #link="{ content }">
        <gl-button
          v-if="canOpenSession"
          variant="link"
          class="gl-align-text-bottom !gl-text-inherit hover:!gl-text-link"
          data-testid="session-button"
          @click="openSession"
        >
          <gl-icon name="session-ai" :size="12" class="gl-align-text-bottom" />
          {{ content }}
        </gl-button>
        <span v-else-if="checkingSessionAccess" data-testid="session-pending">
          <gl-icon name="session-ai" :size="12" class="gl-align-text-bottom" />
          {{ content }}
        </span>
        <template v-else>
          <gl-button
            ref="noAccessButton"
            variant="link"
            disabled
            accessible-disabled
            class="gl-align-text-bottom"
            data-testid="session-no-access"
          >
            <gl-icon name="session-ai" :size="12" variant="disabled" class="gl-align-text-bottom" />
            {{ content }}
          </gl-button>
          <gl-popover
            :target="() => $refs.noAccessButton && $refs.noAccessButton.$el"
            triggers="hover focus"
            placement="top"
            boundary="viewport"
            data-testid="session-no-access-popover"
          >
            {{ unavailableSessionMessage }}
          </gl-popover>
        </template>
      </template>

      <template #agentName>
        <gl-link
          v-if="agentCatalogPath"
          :href="agentCatalogPath"
          variant="meta"
          class="gl-button-text hover:!gl-text-link"
          :class="boldAgentName ? 'gl-font-bold !gl-text-default' : '!gl-text-inherit'"
          data-testid="agent-link"
          >{{ agentName }}</gl-link
        >
        <span
          v-else
          class="gl-button-text"
          :class="{ 'gl-font-bold gl-text-default': boldAgentName }"
          data-testid="agent-name"
          >{{ agentName }}</span
        >
      </template>

      <template #reason>{{ sessionFailureReason }}</template>

      <template #initiatorName>
        <gl-link
          v-if="user.webPath"
          v-bind="initiatorUserPopoverAttributes"
          :href="user.webPath"
          variant="meta"
          class="gl-button-text !gl-text-inherit hover:!gl-text-link"
          data-testid="initiator-link"
          >@{{ user.username }}</gl-link
        >
        <span v-else class="gl-button-text" data-testid="initiator-name">@{{ user.username }}</span>
      </template>
    </gl-sprintf>
  </span>
</template>
