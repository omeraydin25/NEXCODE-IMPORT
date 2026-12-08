<script>
import { GlButton, GlIcon, GlLink, GlPopover, GlSkeletonLoader } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { s__, n__, formatNumber, sprintf } from '~/locale';
import { TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE } from '~/security_configuration/constants';
import { groupSecurityConfigurationPath } from 'ee/lib/utils/path_helpers/group';
import GroupSecurityPostureCountersQuery from 'ee/security_configuration/graphql/scan_profiles/group_security_posture_counters.query.graphql';
import {
  CAPABILITIES_CARD_CONFIG,
  CAPABILITY_NONE_ENABLED,
  CAPABILITY_TRIAGE_AND_REMEDIATION,
  LIGHT_GRAY,
} from '../constants';
import SegmentedBar from './segmented_bar.vue';

export default {
  name: 'CapabilitiesCard',
  components: {
    GlButton,
    GlIcon,
    GlLink,
    GlPopover,
    GlSkeletonLoader,
    SegmentedBar,
  },
  props: {
    fullPath: {
      type: String,
      required: true,
    },
    selectedCapability: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['update:selected-capability'],
  data() {
    return {
      group: null,
      hasError: false,
      isRetrying: false,
    };
  },
  apollo: {
    group: {
      query: GroupSecurityPostureCountersQuery,
      variables() {
        return { fullPath: this.fullPath };
      },
      update({ group }) {
        this.hasError = false;
        return group;
      },
      error(error) {
        this.hasError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.group.loading || this.isRetrying;
    },
    counters() {
      return this.group?.securityPostureCounters ?? {};
    },
    total() {
      return this.counters.total ?? 0;
    },
    countByCapability() {
      const withTriage = this.counters.withTriageCoverage ?? 0;

      return {
        [CAPABILITY_TRIAGE_AND_REMEDIATION]: withTriage,
        [CAPABILITY_NONE_ENABLED]: Math.max(this.total - withTriage, 0),
      };
    },
    rows() {
      return Object.entries(CAPABILITIES_CARD_CONFIG).map(([key, { text, color }]) => {
        const count = this.countByCapability[key];

        return {
          key,
          label: text,
          isSelected: this.selectedCapability === key,
          formattedCount: formatNumber(count),
          formattedPercent: this.total > 0 ? `${Math.round((count / this.total) * 100)}%` : '0%',
          barSegments: [
            { key: 'filled', count, color },
            { key: 'track', count: Math.max(this.total - count, 0), color: LIGHT_GRAY },
          ],
        };
      });
    },
    totalText() {
      return sprintf(
        n__(
          'SecurityInventory|of %{total} project',
          'SecurityInventory|of %{total} projects',
          this.total,
        ),
        { total: formatNumber(this.total) },
      );
    },
    configurationPath() {
      if (!this.group) return null;
      return groupSecurityConfigurationPath(this.fullPath, {
        tab: TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE,
      });
    },
  },
  i18n: {
    title: s__('SecurityInventory|Capabilities enabled'),
  },
  methods: {
    async retry() {
      this.hasError = false;
      this.isRetrying = true;

      try {
        await this.$apollo.queries.group.refetch();
      } catch {
        // The query's error handler reports the failure and shows the error state.
      } finally {
        this.isRetrying = false;
      }
    },
    helpPopoverTarget() {
      return this.$refs.helpTrigger?.$el;
    },
    toggleCapability(capability) {
      const nextCapability = this.selectedCapability === capability ? null : capability;

      this.$emit('update:selected-capability', nextCapability);
    },
  },
};
</script>

<template>
  <div
    class="gl-border gl-mb-5 gl-flex gl-min-w-0 gl-max-w-62 gl-grow gl-basis-48 gl-flex-col gl-rounded-base gl-border-default gl-p-5"
    data-testid="capabilities-card"
  >
    <h2 class="gl-heading-4 gl-mb-3 gl-flex gl-items-center gl-gap-2">
      {{ $options.i18n.title }}
      <gl-button
        ref="helpTrigger"
        icon="information-o"
        variant="link"
        class="gl-text-subtle"
        :aria-label="s__('SecurityInventory|More information about capabilities enabled')"
      />
      <gl-popover :target="helpPopoverTarget" :title="$options.i18n.title">
        <p class="gl-mb-0">
          {{
            s__(
              'SecurityInventory|Counts of projects that have a capability turned on, out of all projects in this group.',
            )
          }}
        </p>
      </gl-popover>
    </h2>

    <gl-skeleton-loader v-if="isLoading" :height="60">
      <rect y="6" width="180" height="12" rx="2" />
      <rect y="26" width="240" height="12" rx="2" />
      <rect y="46" width="140" height="12" rx="2" />
    </gl-skeleton-loader>

    <div
      v-else-if="hasError"
      class="gl-flex gl-items-center gl-gap-3 gl-text-subtle"
      data-testid="capabilities-card-error"
    >
      <gl-icon name="error" variant="danger" />
      <span>{{ s__('SecurityInventory|Failed to load data.') }}</span>
      <gl-button variant="link" data-testid="retry-button" @click="retry">
        {{ __('Try again') }}
      </gl-button>
    </div>

    <template v-else>
      <ul class="gl-m-0 gl-list-none gl-p-0">
        <li
          v-for="row in rows"
          :key="row.key"
          class="gl-mb-3 gl-rounded-base gl-p-2 last:gl-mb-0"
          :class="
            row.isSelected
              ? 'gl-bg-feedback-info gl-font-bold'
              : 'gl-bg-transparent hover:gl-bg-strong'
          "
          :data-testid="`capability-row-${row.key}`"
        >
          <button
            type="button"
            class="gl-w-full gl-border-0 gl-bg-transparent gl-p-0 gl-text-left gl-shadow-none focus:gl-focus"
            :aria-pressed="String(row.isSelected)"
            :data-testid="`capability-button-${row.key}`"
            @click="toggleCapability(row.key)"
          >
            <span class="gl-flex gl-items-center gl-gap-3">
              <span>{{ row.label }}</span>
              <span class="gl-ml-auto">
                <span class="gl-text-subtle" data-testid="row-count">{{ row.formattedCount }}</span>
                <span class="gl-ml-2 gl-font-bold" data-testid="row-percent">{{
                  row.formattedPercent
                }}</span>
              </span>
            </span>
            <segmented-bar class="gl-mt-2" :segments="row.barSegments" />
          </button>
        </li>
      </ul>

      <div class="gl-mt-auto gl-flex gl-items-center gl-gap-3 gl-pt-3 gl-text-subtle">
        <span data-testid="total-projects">{{ totalText }}</span>
        <template v-if="configurationPath">
          <span aria-hidden="true">|</span>
          <gl-link :href="configurationPath" data-testid="view-configuration-link">
            {{ s__('SecurityInventory|View configuration') }}
          </gl-link>
        </template>
      </div>
    </template>
  </div>
</template>
