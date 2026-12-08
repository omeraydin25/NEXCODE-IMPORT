<script>
import {
  GlAlert,
  GlAvatar,
  GlAvatarLink,
  GlKeysetPagination,
  GlLink,
  GlLoadingIcon,
  GlSprintf,
} from '@gitlab/ui';
import { s__ } from '~/locale';
import { InternalEvents } from '~/tracking';
import TimelineEntryItem from '~/vue_shared/components/notes/timeline_entry_item.vue';
import { formatDate } from '~/lib/utils/datetime_utility';
import { formatEventName } from '../utils';

export default {
  name: 'SessionAuditEventsList',
  components: {
    GlAlert,
    GlAvatar,
    GlAvatarLink,
    GlKeysetPagination,
    GlLink,
    GlLoadingIcon,
    GlSprintf,
    TimelineEntryItem,
  },
  mixins: [InternalEvents.mixin()],
  props: {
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
  },
  emits: ['select', 'next', 'prev'],
  computed: {
    hasEvents() {
      return this.events.length > 0;
    },
  },
  methods: {
    formatEventDate(dateString) {
      return formatDate(dateString, 'yyyy-mm-dd HH:MM:ss Z');
    },
    formatEventName,
    attributionMessage(event) {
      return event.humanAuthor
        ? s__('AgentArtifacts|%{author} on behalf of %{humanAuthor}')
        : this.$options.i18n.authorOnly;
    },
    // The links stop propagation so the row does not open, which also keeps
    // the click from the document-level data-event handler.
    trackUserLinkClick() {
      this.trackEvent('click_linked_item_on_ai_audit_events_report', {
        label: 'user',
        property: 'drawer',
      });
    },
  },
  i18n: {
    authorOnly: '%{author}',
  },
};
</script>

<template>
  <div data-testid="session-audit-events-list">
    <h5 class="gl-heading-5">{{ s__('AgentArtifacts|Audit events') }}</h5>

    <gl-alert v-if="hasError" variant="danger" :dismissible="false" class="gl-mb-5">
      {{ s__('AgentArtifacts|Failed to load audit events.') }}
    </gl-alert>

    <gl-loading-icon v-else-if="isLoading" size="md" class="gl-my-4" />

    <template v-else>
      <div v-if="hasEvents" class="issuable-discussion" data-testid="audit-events-timeline">
        <ul class="notes main-notes-list timeline">
          <timeline-entry-item
            v-for="event in events"
            :key="event.id"
            class="note note-wrapper note-comment"
          >
            <div
              class="system-note-dot gl-relative -gl-top-1 gl-float-left gl-ml-4 gl-mt-3 gl-h-3 gl-w-3 gl-rounded-full gl-border-2 gl-border-solid gl-border-subtle"
            ></div>
            <div
              class="gl-ml-8 gl-cursor-pointer gl-rounded-lg gl-bg-gray-10 gl-px-3 gl-py-2"
              role="button"
              tabindex="0"
              data-testid="audit-event-row"
              @click="$emit('select', event)"
              @keydown.enter="$emit('select', event)"
              @keydown.space.prevent="$emit('select', event)"
            >
              <span class="gl-mb-2 gl-block gl-text-sm gl-text-subtle" data-testid="event-date">{{
                formatEventDate(event.createdAt)
              }}</span>
              <span class="gl-block gl-text-400 gl-font-bold" data-testid="event-name">{{
                formatEventName(event.eventName)
              }}</span>
              <div
                v-if="event.author"
                class="gl-mt-2 gl-flex gl-flex-wrap gl-items-center gl-gap-2 gl-text-sm gl-text-subtle"
                data-testid="event-attribution"
              >
                <gl-sprintf :message="attributionMessage(event)">
                  <template #author>
                    <gl-avatar-link :href="event.author.webPath" @click.stop="trackUserLinkClick">
                      <gl-avatar
                        :src="event.author.avatarUrl"
                        :entity-name="event.author.name"
                        :size="16"
                      />
                    </gl-avatar-link>
                    <gl-link
                      :href="event.author.webPath"
                      class="gl-text-sm gl-text-subtle"
                      data-testid="event-author"
                      @click.stop="trackUserLinkClick"
                      >{{ event.author.name }}</gl-link
                    >
                  </template>
                  <template #humanAuthor>
                    <gl-avatar-link
                      :href="event.humanAuthor.webPath"
                      @click.stop="trackUserLinkClick"
                    >
                      <gl-avatar
                        :src="event.humanAuthor.avatarUrl"
                        :entity-name="event.humanAuthor.name"
                        :size="16"
                      />
                    </gl-avatar-link>
                    <gl-link
                      :href="event.humanAuthor.webPath"
                      class="gl-text-sm gl-text-subtle"
                      data-testid="event-human-author"
                      @click.stop="trackUserLinkClick"
                      >{{ event.humanAuthor.name }}</gl-link
                    >
                  </template>
                </gl-sprintf>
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
