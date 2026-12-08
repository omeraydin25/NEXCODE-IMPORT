<script>
import {
  GlAttributeList,
  GlAvatar,
  GlAvatarLink,
  GlButton,
  GlLink,
  GlTooltipDirective,
  GlTruncate,
} from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import { formatDate } from '~/lib/utils/datetime_utility';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { LONG_DATE_FORMAT_WITH_TZ } from '~/vue_shared/constants';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { agentLogo, agentLogoClass } from 'ee/ai/governance/utils';
import {
  EM_DASH,
  formatSessionName,
  formatUsage,
  getClientType,
  usageEmptyTooltip,
} from '../utils';
import ClientTypeIcon from './client_type_icon.vue';
import SessionAuditEventsList from './session_audit_events_list.vue';
import SessionLinkedItems from './session_linked_items.vue';
import ViolationsBadge from './violations_badge.vue';

const ROW_TYPES = {
  session: 'session',
  user: 'user',
  date: 'date',
  project: 'project',
  clientType: 'clientType',
  usage: 'usage',
  model: 'model',
};

export default {
  name: 'SessionDetailsBody',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    GlAttributeList,
    GlAvatar,
    GlAvatarLink,
    GlButton,
    GlLink,
    GlTruncate,
    CrudComponent,
    ClientTypeIcon,
    SessionAuditEventsList,
    SessionLinkedItems,
    ViolationsBadge,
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
    // The dashboard side panel's layout: a "Session #id" title and stacked details.
    panelLayout: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['select', 'next', 'prev'],
  computed: {
    formattedName() {
      return formatSessionName(this.activeItem);
    },
    panelTitle() {
      return sprintf(s__('AgentArtifacts|Session #%{id}'), { id: this.activeItem.sessionId ?? '' });
    },
    formattedDate() {
      return formatDate(this.activeItem?.sessionStartedAt, LONG_DATE_FORMAT_WITH_TZ);
    },
    sessionDetailsUrl() {
      return this.activeItem?.webPath;
    },
    downloadPath() {
      return this.activeItem?.downloadPath;
    },
    clientType() {
      return getClientType(this.activeItem);
    },
    clientTypeLogo() {
      return agentLogo(this.activeItem?.agentType);
    },
    clientTypeLogoClass() {
      return agentLogoClass(this.activeItem?.agentType);
    },
    // Usage comes from the sessions API only, so the legacy field never shows the rows.
    usageEnabled() {
      return Boolean(
        this.glFeatures.aiGovernanceSessionsApi && this.glFeatures.aiGovernanceSessionUsage,
      );
    },
    hasUsage() {
      return this.activeItem.usage?.status === 'AVAILABLE';
    },
    usageEmptyTooltip() {
      return usageEmptyTooltip(this.activeItem);
    },
    hasLinks() {
      return Boolean(
        this.links?.startedFrom?.length || this.links?.created?.length || this.links?.hasMore,
      );
    },
    // `text` is the plain fallback GlAttributeList validates and renders when a
    // row has no richer treatment in the #description slot.
    detailItems() {
      const { activeItem } = this;
      const items = [];

      if (activeItem.project) {
        items.push({
          type: ROW_TYPES.session,
          icon: 'session-ai',
          label: s__('AgentArtifacts|Session'),
          text: `#${activeItem.sessionId ?? ''}`,
        });
      }

      items.push(
        {
          type: ROW_TYPES.user,
          icon: 'user',
          label: __('User'),
          text: activeItem.triggeredBy?.name || EM_DASH,
        },
        {
          type: ROW_TYPES.date,
          icon: 'clock',
          label: __('Date'),
          text: this.formattedDate,
        },
      );

      items.push({
        type: ROW_TYPES.project,
        icon: 'project',
        label: __('Project'),
        text: activeItem.project?.name || EM_DASH,
      });

      items.push({
        type: ROW_TYPES.clientType,
        icon: 'agent-ai',
        label: s__('AgentArtifacts|Client type'),
        text: this.clientType.name,
      });

      if (this.usageEnabled) {
        items.push({
          type: ROW_TYPES.usage,
          icon: 'gitlab-credits',
          label: s__('AgentArtifacts|Usage'),
          text: formatUsage(activeItem.usage),
        });

        if (activeItem.usage?.primaryModel) {
          items.push({
            type: ROW_TYPES.model,
            icon: 'model-registry',
            label: s__('AgentArtifacts|Model'),
            text: activeItem.usage.primaryModel,
          });
        }
      }

      return items;
    },
  },
  rowTypes: ROW_TYPES,
};
</script>

<template>
  <div>
    <div
      class="gl-mt-6 gl-flex gl-items-center gl-justify-between gl-gap-3"
      :class="{ 'gl-flex-wrap': panelLayout }"
    >
      <h2 v-if="panelLayout" class="gl-heading-2 gl-m-0" data-testid="session-content-title">
        {{ panelTitle }}
      </h2>
      <h4 v-else class="gl-m-0" data-testid="session-content-title">
        {{ formattedName }}
      </h4>
      <div class="gl-flex gl-flex-wrap gl-gap-3">
        <slot name="actions" />
        <gl-button
          v-if="downloadPath"
          icon="download"
          :href="downloadPath"
          data-testid="download-audit-artifact-button"
        >
          {{ s__('AgentArtifacts|Download Session Artifacts') }}
        </gl-button>
      </div>
    </div>
    <violations-badge :count="activeItem.violationsCount" class="gl-mt-3" />

    <crud-component :title="s__('AgentArtifacts|Session details')" class="gl-mt-6" is-collapsible>
      <template v-if="sessionDetailsUrl" #actions>
        <gl-button
          :href="sessionDetailsUrl"
          size="small"
          data-testid="view-full-session-details-button"
        >
          {{ s__('AgentArtifacts|View full session details') }}
        </gl-button>
      </template>

      <div class="gl-@container">
        <gl-attribute-list :layout="panelLayout ? 'vertical' : 'horizontal'" :items="detailItems">
          <template #description="{ item }">
            <template v-if="item.type === $options.rowTypes.session">
              <gl-link
                v-if="sessionDetailsUrl"
                :href="sessionDetailsUrl"
                data-testid="session-link"
              >
                {{ item.text }}
              </gl-link>
              <span v-else class="gl-break-all" data-testid="session-text">{{ item.text }}</span>
            </template>

            <template v-else-if="item.type === $options.rowTypes.user">
              <span
                v-if="activeItem.triggeredBy"
                class="gl-flex gl-items-center gl-gap-2"
                data-testid="user-content"
              >
                <gl-avatar-link :href="activeItem.triggeredBy.webPath">
                  <gl-avatar
                    :src="activeItem.triggeredBy.avatarUrl"
                    :entity-name="activeItem.triggeredBy.name"
                    :size="16"
                    data-testid="user-avatar"
                  />
                </gl-avatar-link>
                <gl-link :href="activeItem.triggeredBy.webPath" data-testid="user-link">{{
                  activeItem.triggeredBy.name
                }}</gl-link>
              </span>
              <span v-else class="gl-text-subtle" data-testid="user-empty">{{ item.text }}</span>
            </template>

            <span v-else-if="item.type === $options.rowTypes.date" data-testid="formatted-date">{{
              item.text
            }}</span>

            <template v-else-if="item.type === $options.rowTypes.project">
              <gl-link
                v-if="activeItem.project"
                :href="activeItem.project.webPath"
                class="gl-block gl-min-w-0 gl-truncate"
                data-testid="project-link"
              >
                <gl-truncate :text="item.text" with-tooltip />
              </gl-link>
              <span v-else class="gl-text-subtle" data-testid="project-empty">{{ item.text }}</span>
            </template>

            <span
              v-else-if="item.type === $options.rowTypes.clientType"
              class="gl-flex gl-items-center gl-gap-2"
              data-testid="client-type-name"
            >
              <client-type-icon
                :client-type="clientType"
                :logo="clientTypeLogo"
                :logo-class="clientTypeLogoClass"
                data-testid="client-type-icon"
              />
              {{ item.text }}
            </span>

            <template v-else-if="item.type === $options.rowTypes.usage">
              <span v-if="hasUsage" data-testid="usage">{{ item.text }}</span>
              <span
                v-else
                v-gl-tooltip
                tabindex="0"
                :title="usageEmptyTooltip"
                class="gl-text-subtle"
                data-testid="usage-empty"
                >{{ item.text }}</span
              >
            </template>

            <span v-else-if="item.type === $options.rowTypes.model" data-testid="model">{{
              item.text
            }}</span>
          </template>
        </gl-attribute-list>
      </div>
    </crud-component>

    <session-linked-items
      v-if="hasLinks"
      :started-from="links.startedFrom"
      :created="links.created"
      :has-more="links.hasMore"
      :session-path="sessionDetailsUrl"
      class="gl-mt-6"
    />

    <session-audit-events-list
      v-if="sessionId"
      :events="events"
      :page-info="pageInfo"
      :is-loading="isLoading"
      :has-error="hasError"
      class="gl-mt-6"
      @select="$emit('select', $event)"
      @next="$emit('next', $event)"
      @prev="$emit('prev', $event)"
    />
  </div>
</template>
