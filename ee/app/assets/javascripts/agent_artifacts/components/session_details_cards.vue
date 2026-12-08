<script>
import {
  GlAvatar,
  GlAvatarLink,
  GlCard,
  GlIcon,
  GlLink,
  GlTooltipDirective,
  GlTruncate,
} from '@gitlab/ui';
import { __, s__ } from '~/locale';
import { formatDate } from '~/lib/utils/datetime_utility';
import { LONG_DATE_FORMAT_WITH_TZ } from '~/vue_shared/constants';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { agentLogo, agentLogoClass, formatSessionSource } from 'ee/ai/governance/utils';
import {
  EM_DASH,
  formatSessionName,
  formatUsage,
  getClientType,
  usageEmptyTooltip,
} from '../utils';
import ClientTypeIcon from './client_type_icon.vue';
import SessionActionsTimeline from './session_actions_timeline.vue';
import SessionLinkedItems from './session_linked_items.vue';
import ViolationsBadge from './violations_badge.vue';

const DETAIL_TYPES = {
  agent: 'agent',
  date: 'date',
  clientType: 'clientType',
  user: 'user',
  project: 'project',
  usage: 'usage',
  model: 'model',
};

const DETAILS = [
  { type: DETAIL_TYPES.agent, icon: 'agent-ai', label: s__('AgentArtifacts|Agent') },
  { type: DETAIL_TYPES.date, icon: 'clock', label: __('Date') },
  { type: DETAIL_TYPES.clientType, icon: 'connected', label: s__('AgentArtifacts|Client type') },
  { type: DETAIL_TYPES.user, icon: 'user', label: __('User') },
  { type: DETAIL_TYPES.project, icon: 'project', label: __('Project') },
];

const USAGE_DETAIL = {
  type: DETAIL_TYPES.usage,
  icon: 'gitlab-credits',
  label: s__('AgentArtifacts|Usage'),
};
const MODEL_DETAIL = {
  type: DETAIL_TYPES.model,
  icon: 'model-registry',
  label: s__('AgentArtifacts|Model'),
};

// The session detail layout of the dashboard drawer: Details, Linked items and Actions cards.
export default {
  name: 'SessionDetailsCards',
  components: {
    ClientTypeIcon,
    GlAvatar,
    GlAvatarLink,
    GlCard,
    GlIcon,
    GlLink,
    GlTruncate,
    SessionActionsTimeline,
    SessionLinkedItems,
    ViolationsBadge,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    activeItem: {
      type: Object,
      required: true,
    },
    sessionId: {
      type: String,
      required: false,
      default: null,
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
    links: {
      type: Object,
      required: false,
      default: null,
    },
    flowName: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['next', 'prev'],
  computed: {
    clientType() {
      return getClientType(this.activeItem);
    },
    clientTypeLogo() {
      return agentLogo(this.activeItem.agentType);
    },
    clientTypeLogoClass() {
      return agentLogoClass(this.activeItem.agentType);
    },
    // GitLab Duo sessions name the flow that ran, which the agent name alone does not.
    formattedFlowName() {
      return this.activeItem.flowType ? formatSessionName(this.activeItem) : null;
    },
    sourceLabel() {
      return formatSessionSource(this.activeItem) || EM_DASH;
    },
    formattedDate() {
      return formatDate(this.activeItem.sessionStartedAt, LONG_DATE_FORMAT_WITH_TZ);
    },
    // Usage comes from the sessions API only, as on the Audit events tab.
    usageEnabled() {
      return Boolean(
        this.glFeatures.aiGovernanceSessionsApi && this.glFeatures.aiGovernanceSessionUsage,
      );
    },
    details() {
      if (!this.usageEnabled) return DETAILS;

      return [
        ...DETAILS,
        USAGE_DETAIL,
        ...(this.activeItem.usage?.primaryModel ? [MODEL_DETAIL] : []),
      ];
    },
    hasUsage() {
      return this.activeItem.usage?.status === 'AVAILABLE';
    },
    usageText() {
      return formatUsage(this.activeItem.usage);
    },
    usageEmptyTooltip() {
      return usageEmptyTooltip(this.activeItem);
    },
    hasLinks() {
      return Boolean(
        this.links?.startedFrom?.length || this.links?.created?.length || this.links?.hasMore,
      );
    },
  },
  detailTypes: DETAIL_TYPES,
  EM_DASH,
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-5" data-testid="session-details-cards">
    <violations-badge :count="activeItem.violationsCount" class="gl-self-start" />
    <gl-card body-class="!gl-py-5" data-testid="session-details-card">
      <template #header>
        <h3>{{ s__('AgentArtifacts|Details') }}</h3>
      </template>

      <div class="gl-@container">
        <dl class="gl-m-0 gl-grid gl-grid-cols-1 gl-gap-x-5 gl-gap-y-6 @sm:gl-grid-cols-3">
          <div
            v-for="detail in details"
            :key="detail.type"
            class="gl-min-w-0"
            :data-testid="`session-detail-${detail.type}`"
          >
            <dt class="gl-flex gl-items-center gl-gap-2 gl-font-bold gl-text-strong">
              <gl-icon :name="detail.icon" variant="strong" class="gl-shrink-0" />
              {{ detail.label }}
            </dt>
            <dd class="gl-m-0 gl-mt-3 gl-min-w-0">
              <template v-if="detail.type === $options.detailTypes.agent">
                <span class="gl-flex gl-items-center gl-gap-2">
                  <client-type-icon
                    :client-type="clientType"
                    :logo="clientTypeLogo"
                    :logo-class="clientTypeLogoClass"
                  />
                  <span class="gl-font-bold" data-testid="agent-name">{{ clientType.name }}</span>
                </span>
                <span
                  v-if="formattedFlowName"
                  class="gl-mt-1 gl-block gl-text-sm gl-text-subtle"
                  data-testid="agent-flow"
                  >{{ formattedFlowName }}</span
                >
              </template>

              <span
                v-else-if="detail.type === $options.detailTypes.date"
                data-testid="formatted-date"
                >{{ formattedDate }}</span
              >

              <span
                v-else-if="detail.type === $options.detailTypes.clientType"
                data-testid="client-type"
                >{{ sourceLabel }}</span
              >

              <template v-else-if="detail.type === $options.detailTypes.user">
                <span
                  v-if="activeItem.triggeredBy"
                  class="gl-flex gl-min-w-0 gl-items-center gl-gap-2"
                  data-testid="user-content"
                >
                  <gl-avatar-link :href="activeItem.triggeredBy.webPath">
                    <gl-avatar
                      :src="activeItem.triggeredBy.avatarUrl"
                      :entity-name="activeItem.triggeredBy.name"
                      :size="16"
                    />
                  </gl-avatar-link>
                  <gl-link
                    :href="activeItem.triggeredBy.webPath"
                    class="gl-min-w-0 gl-font-bold"
                    data-testid="user-link"
                  >
                    <gl-truncate :text="activeItem.triggeredBy.name" with-tooltip />
                  </gl-link>
                </span>
                <span v-else class="gl-text-subtle" data-testid="user-empty">{{
                  $options.EM_DASH
                }}</span>
              </template>

              <template v-else-if="detail.type === $options.detailTypes.project">
                <span
                  v-if="activeItem.project"
                  class="gl-flex gl-min-w-0 gl-items-center gl-gap-2"
                  data-testid="project-content"
                >
                  <gl-avatar
                    :entity-name="activeItem.project.name"
                    shape="rect"
                    :size="16"
                    class="gl-shrink-0"
                  />
                  <gl-link
                    :href="activeItem.project.webPath"
                    class="gl-min-w-0 gl-font-bold"
                    data-testid="project-link"
                  >
                    <gl-truncate :text="activeItem.project.name" with-tooltip />
                  </gl-link>
                </span>
                <span v-else class="gl-text-subtle" data-testid="project-empty">{{
                  $options.EM_DASH
                }}</span>
              </template>

              <template v-else-if="detail.type === $options.detailTypes.usage">
                <span v-if="hasUsage" data-testid="usage">{{ usageText }}</span>
                <span
                  v-else
                  v-gl-tooltip
                  tabindex="0"
                  :title="usageEmptyTooltip"
                  class="gl-text-subtle"
                  data-testid="usage-empty"
                  >{{ usageText }}</span
                >
              </template>

              <span v-else-if="detail.type === $options.detailTypes.model" data-testid="model">{{
                activeItem.usage.primaryModel
              }}</span>
            </dd>
          </div>
        </dl>
      </div>
    </gl-card>

    <gl-card v-if="hasLinks" data-testid="session-linked-items-card">
      <template #header>
        <h3>{{ s__('AgentArtifacts|Linked items') }}</h3>
      </template>

      <session-linked-items
        :started-from="links.startedFrom"
        :created="links.created"
        :has-more="links.hasMore"
        :session-path="activeItem.webPath"
        frameless
      />
    </gl-card>

    <gl-card v-if="sessionId" data-testid="session-actions-card">
      <template #header>
        <h3>{{ __('Actions') }}</h3>
      </template>

      <session-actions-timeline
        :active-item="activeItem"
        :events="events"
        :page-info="pageInfo"
        :is-loading="isLoading"
        :has-error="hasError"
        :flow-name="flowName"
        @next="$emit('next', $event)"
        @prev="$emit('prev', $event)"
      />
    </gl-card>
  </div>
</template>
