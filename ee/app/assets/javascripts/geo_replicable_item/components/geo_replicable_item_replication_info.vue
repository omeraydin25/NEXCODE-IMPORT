<script>
import { GlSprintf, GlBadge, GlCard, GlPopover, GlButton } from '@gitlab/ui';
import { REPLICATION_STATUS_STATES } from 'ee/geo_shared/constants';
import TimeAgo from '~/vue_shared/components/time_ago_tooltip.vue';
import HelpIcon from '~/vue_shared/components/help_icon/help_icon.vue';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';

export default {
  name: 'GeoReplicableItemReplicationInfo',
  components: {
    GlSprintf,
    GlBadge,
    GlCard,
    GlPopover,
    GlButton,
    TimeAgo,
    HelpIcon,
    HelpPageLink,
  },
  props: {
    replicableItem: {
      type: Object,
      required: true,
    },
  },
  emits: ['resync'],
  computed: {
    replicationStatus() {
      return (
        REPLICATION_STATUS_STATES[this.replicableItem?.state] || REPLICATION_STATUS_STATES.UNKNOWN
      );
    },
    replicationFailure() {
      return this.replicableItem?.state === REPLICATION_STATUS_STATES.FAILED.value;
    },
  },
};
</script>

<template>
  <gl-card>
    <template #header>
      <div class="gl-flex gl-items-center">
        <h5 class="gl-my-0">{{ s__('Geo|Replication information') }}</h5>
        <help-icon id="replication-information-help-icon" class="gl-ml-2" />
        <gl-popover
          target="replication-information-help-icon"
          placement="top"
          triggers="hover focus"
        >
          <p>
            {{
              s__(
                'Geo|Shows the current replication status of this registry and whether it has encountered any issues during the replication process.',
              )
            }}
          </p>
          <help-page-link href="administration/geo/setup/database">{{
            __('Learn more')
          }}</help-page-link>
        </gl-popover>
        <gl-button class="gl-ml-auto" @click="$emit('resync')">{{ s__('Geo|Resync') }}</gl-button>
      </div>
    </template>

    <div class="gl-flex gl-flex-col gl-gap-4">
      <p class="gl-mb-0">
        <gl-sprintf :message="s__('Geo|Status: %{badge}')">
          <template #badge>
            <gl-badge :variant="replicationStatus.variant">{{ replicationStatus.title }}</gl-badge>
          </template>
        </gl-sprintf>
      </p>

      <p v-if="replicableItem.missingOnPrimary" class="gl-mb-0 gl-font-bold gl-text-red-700">
        {{ s__('Geo|Missing on Primary!') }}
      </p>

      <template v-if="replicationFailure">
        <p class="gl-mb-0">
          <gl-sprintf :message="s__('Geo|Error: %{message}')">
            <template #message>
              <span class="gl-font-bold gl-text-red-700">{{
                replicableItem.lastSyncFailure || __('Unknown')
              }}</span>
            </template>
          </gl-sprintf>
        </p>

        <p class="gl-mb-0">
          <gl-sprintf :message="s__('Geo|Troubleshooting: %{link}')">
            <template #link>
              <help-page-link
                href="administration/geo/replication/troubleshooting/synchronization_verification"
                target="_blank"
                data-testid="replication-failure-troubleshooting-link"
                >{{ s__('Geo|View troubleshooting docs') }}</help-page-link
              >
            </template>
          </gl-sprintf>
        </p>

        <p class="gl-mb-0 gl-font-bold">
          <gl-sprintf
            :message="
              s__(
                'Geo|%{noBoldStart}Next sync retry:%{noBoldEnd} Retry #%{retryCount} scheduled %{timeAgo}',
              )
            "
          >
            <template #noBold="{ content }">
              <span class="gl-font-normal">{{ content }}</span>
            </template>
            <template #retryCount>
              <span>{{ replicableItem.retryCount }}</span>
            </template>
            <template #timeAgo>
              <time-ago :time="replicableItem.retryAt" data-testid="retry-at-time-ago" />
            </template>
          </gl-sprintf>
        </p>
      </template>

      <p class="gl-mb-0">
        <gl-sprintf :message="s__('Geo|Last synced: %{timeAgo}')">
          <template #timeAgo>
            <time-ago
              :time="replicableItem.lastSyncedAt"
              class="gl-font-bold"
              data-testid="last-synced-at-time-ago"
            />
          </template>
        </gl-sprintf>
      </p>
    </div>
  </gl-card>
</template>
