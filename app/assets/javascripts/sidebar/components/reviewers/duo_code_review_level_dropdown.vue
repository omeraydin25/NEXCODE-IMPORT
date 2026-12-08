<script>
import { GlBadge, GlDisclosureDropdown } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { DUO_CODE_REVIEW_LEVELS } from '../../constants';

export default {
  name: 'DuoCodeReviewLevelDropdown',
  components: {
    GlBadge,
    GlDisclosureDropdown,
  },
  props: {
    lastLevel: {
      type: String,
      required: false,
      default: null,
    },
    defaultLevel: {
      type: String,
      required: true,
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['select'],
  computed: {
    levelText() {
      return DUO_CODE_REVIEW_LEVELS[this.lastLevel || this.defaultLevel].text;
    },
    toggleAriaLabel() {
      return sprintf(s__('DuoCodeReview|Review level: %{level}'), { level: this.levelText });
    },
    items() {
      return Object.entries(DUO_CODE_REVIEW_LEVELS).map(([level, { text, description }]) => ({
        text,
        description,
        badges: [
          level === this.lastLevel && s__('DuoCodeReview|Last run'),
          level === this.defaultLevel && s__('DuoCodeReview|Default'),
        ].filter(Boolean),
        action: () => this.$emit('select', level),
      }));
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown
    :items="items"
    :toggle-text="levelText"
    :toggle-aria-label="toggleAriaLabel"
    :disabled="disabled"
    category="tertiary"
    size="small"
    toggle-class="!gl-text-subtle"
    positioning-strategy="fixed"
  >
    <template #header>
      <div
        class="gl-border-b-1 gl-border-b-dropdown-divider gl-p-3 gl-text-sm gl-font-bold gl-text-strong gl-border-b-solid"
      >
        {{ s__('DuoCodeReview|Review level') }}
      </div>
    </template>
    <template #list-item="{ item }">
      <span class="gl-flex gl-items-center gl-gap-2 gl-font-bold">
        {{ item.text }}
        <gl-badge v-for="badge in item.badges" :key="badge" variant="neutral">{{ badge }}</gl-badge>
      </span>
      <span class="gl-block gl-text-sm gl-text-subtle">{{ item.description }}</span>
    </template>
  </gl-disclosure-dropdown>
</template>
