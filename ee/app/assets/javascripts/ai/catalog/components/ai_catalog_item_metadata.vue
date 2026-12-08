<script>
import { GlBadge, GlIcon, GlLink, GlTooltipDirective } from '@gitlab/ui';
import { n__, s__ } from '~/locale';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { getByVersionKey, isFirstItemVersion, isGitLabMaintainedItem } from 'ee/ai/catalog/utils';
import { getRegistryItem } from 'ee/ai/catalog/item_type_registry';
import {
  AI_CATALOG_TYPE_AGENT,
  AI_CATALOG_TYPE_THIRD_PARTY_FLOW,
  VISIBILITY_LEVEL_BADGE_VARIANT,
  VISIBILITY_LEVEL_LABELS,
  VISIBILITY_TYPE_ICON,
} from '../constants';
import AiCatalogItemAuthor from './ai_catalog_item_author.vue';

export default {
  name: 'AiCatalogItemMetadata',
  components: {
    AiCatalogItemAuthor,
    GlBadge,
    GlIcon,
    GlLink,
    TimeAgoTooltip,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
    versionKey: {
      type: String,
      required: true,
    },
  },
  computed: {
    activeVersion() {
      return getByVersionKey(this.item, this.versionKey);
    },
    isGitLabMaintained() {
      return isGitLabMaintainedItem(this.item);
    },
    visibility() {
      const { visibility } = this.item;
      if (!visibility) return null;

      return {
        icon: VISIBILITY_TYPE_ICON[visibility],
        text: VISIBILITY_LEVEL_LABELS[visibility],
        variant: VISIBILITY_LEVEL_BADGE_VARIANT[visibility],
        tooltip: getRegistryItem(this.item.itemType).visibilityDescriptions[visibility],
      };
    },
    type() {
      if (this.item.itemType === AI_CATALOG_TYPE_THIRD_PARTY_FLOW) {
        return {
          icon: 'connected',
          text: s__('AICatalog|External'),
          tooltip: s__('AICatalog|Connects to an AI model provider outside GitLab.'),
        };
      }
      if (this.item.foundational) {
        return { icon: 'tanuki-verified', text: s__('AICatalog|Foundational') };
      }
      return {
        icon: this.item.itemType === AI_CATALOG_TYPE_AGENT ? 'agent-ai' : 'pencil-square',
        text: s__('AICatalog|Custom'),
      };
    },
    usageText() {
      const count = this.item.last30DayUsageCount;
      if (count === undefined || getRegistryItem(this.item.itemType).hideUsageCount) return null;

      return n__(
        'AICatalog|%d project in the last 30 days',
        'AICatalog|%d projects in the last 30 days',
        count,
      );
    },
    versionName() {
      return this.activeVersion?.humanVersionName;
    },
    isFirstVersion() {
      return isFirstItemVersion(this.item, this.activeVersion);
    },
    showVersion() {
      return Boolean(this.versionName) || !this.isFirstVersion;
    },
    managedByProject() {
      return this.isGitLabMaintained ? null : this.item.project;
    },
    showManagedBy() {
      return this.isGitLabMaintained || Boolean(this.managedByProject);
    },
    showSource() {
      return this.isFirstVersion || this.showManagedBy;
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col">
    <section
      class="gl-border-b gl-pb-5 last:gl-border-b-0"
      aria-labelledby="ai-catalog-metadata-about"
      data-testid="metadata-section-about"
    >
      <h2 id="ai-catalog-metadata-about" class="gl-heading-5 gl-mb-4">
        {{ s__('AICatalog|About') }}
      </h2>
      <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-4">
        <div v-if="visibility">
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Visibility') }}
          </dt>
          <dd class="gl-m-0">
            <span
              v-gl-tooltip="visibility.tooltip"
              :tabindex="visibility.tooltip ? 0 : null"
              class="gl-inline-flex"
              data-testid="metadata-visibility"
            >
              <gl-badge :icon="visibility.icon" :variant="visibility.variant">
                {{ visibility.text }}
              </gl-badge>
            </span>
          </dd>
        </div>
        <div>
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Type') }}
          </dt>
          <dd class="gl-m-0">
            <span
              v-gl-tooltip="type.tooltip"
              :tabindex="type.tooltip ? 0 : null"
              class="gl-inline-flex gl-items-center gl-gap-2"
              data-testid="metadata-type"
            >
              <gl-icon :name="type.icon" variant="subtle" />
              {{ type.text }}
            </span>
          </dd>
        </div>
        <div v-if="usageText">
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Usage') }}
          </dt>
          <dd class="gl-m-0" data-testid="metadata-usage-count">{{ usageText }}</dd>
        </div>
      </dl>
    </section>

    <section
      v-if="showVersion"
      class="gl-border-b gl-py-5 last:gl-border-b-0"
      aria-labelledby="ai-catalog-metadata-version"
      data-testid="metadata-section-version"
    >
      <h2 id="ai-catalog-metadata-version" class="gl-heading-5 gl-mb-4">
        {{ s__('AICatalog|Version') }}
      </h2>
      <p v-if="versionName" class="gl-mb-4 last:gl-mb-0" data-testid="metadata-version">
        {{ versionName }}
      </p>
      <dl v-if="!isFirstVersion" class="gl-m-0 gl-flex gl-flex-col gl-gap-4">
        <div>
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Updated') }}
          </dt>
          <dd class="gl-m-0" data-testid="metadata-updated-at">
            <time-ago-tooltip :time="activeVersion.createdAt" />
          </dd>
        </div>
        <div>
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Updated by') }}
          </dt>
          <dd class="gl-m-0" data-testid="metadata-updated-by">
            <ai-catalog-item-author :item="item" :version="activeVersion" />
          </dd>
        </div>
      </dl>
    </section>

    <section
      v-if="showSource"
      class="gl-pt-5"
      aria-labelledby="ai-catalog-metadata-source"
      data-testid="metadata-section-source"
    >
      <h2 id="ai-catalog-metadata-source" class="gl-heading-5 gl-mb-4">
        {{ s__('AICatalog|Source') }}
      </h2>
      <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-4">
        <div v-if="isFirstVersion">
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Created by') }}
          </dt>
          <dd class="gl-m-0" data-testid="metadata-created-by">
            <ai-catalog-item-author :item="item" :version="activeVersion" />
          </dd>
        </div>
        <div v-if="showManagedBy">
          <dt class="gl-mb-1 gl-text-sm gl-font-normal gl-text-subtle">
            {{ s__('AICatalog|Managed by') }}
          </dt>
          <dd
            v-if="isGitLabMaintained"
            class="gl-m-0 gl-flex gl-items-start gl-gap-2"
            data-testid="metadata-gitlab-maintained"
          >
            <gl-icon name="tanuki-verified" variant="subtle" class="gl-mt-1 gl-shrink-0" />
            {{ __('GitLab') }}
          </dd>
          <dd v-else class="gl-m-0 gl-break-words" data-testid="metadata-managed-by">
            <gl-link :href="managedByProject.webPath">
              {{ managedByProject.nameWithNamespace }}
            </gl-link>
          </dd>
        </div>
      </dl>
    </section>
  </div>
</template>
