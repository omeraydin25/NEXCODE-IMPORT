<script>
import { GlBadge, GlButton, GlIcon, GlLink, GlTooltipDirective } from '@gitlab/ui';
import { sprintf, __, s__ } from '~/locale';
import { TIERS, ITEM_VARIANTS, LABEL_TYPE_ENHANCED } from './constants';

export default {
  name: 'FeatureLibraryItem',
  components: { GlBadge, GlButton, GlIcon, GlLink },
  directives: { GlTooltip: GlTooltipDirective },
  props: {
    supportsPins: {
      type: Boolean,
      required: false,
      default: false,
    },
    item: {
      type: Object,
      required: true,
    },
    pinned: {
      type: Boolean,
      required: false,
      default: false,
    },
    // Set when the tile sits on an already-tinted surface, so the hovered
    // tile gets a solid fill under its shadow.
    solidBackground: {
      type: Boolean,
      required: false,
      default: false,
    },
    variant: {
      type: String,
      required: false,
      default: ITEM_VARIANTS.DEFAULT,
      validator: (value) => Object.values(ITEM_VARIANTS).includes(value),
    },
  },
  emits: ['pin-toggle', 'navigate', 'learn-more'],
  data() {
    return {
      descriptionTruncated: false,
    };
  },
  computed: {
    descriptionTooltip() {
      return this.descriptionTruncated ? this.item.description : '';
    },
    isExploreItem() {
      return this.variant === ITEM_VARIANTS.EXPLORE;
    },
    showPin() {
      return !this.isExploreItem && this.supportsPins;
    },
    showPinnedState() {
      return this.showPin && this.pinned;
    },
    titleHref() {
      return this.isExploreItem ? this.item.docs_url : this.item.link;
    },
    rowClasses() {
      return [
        this.showPinnedState ? 'gl-border-subtle' : 'gl-border-transparent',
        this.solidBackground ? 'hover:gl-bg-default' : 'hover:gl-bg-section',
      ];
    },
    enhancedLabel() {
      return this.item.label?.type === LABEL_TYPE_ENHANCED ? this.item.label.text : '';
    },
    tierLabel() {
      // The server sends tierGated: false when the viewer's plan already includes the tier.
      if (this.item.tierGated === false) return '';

      switch (this.item.tier) {
        case TIERS.PREMIUM:
          return __('Premium');
        case TIERS.ULTIMATE:
          return __('Ultimate');
        case TIERS.ADD_ON:
          return __('Add-on');
        default:
          return '';
      }
    },
    learnMoreAriaLabel() {
      return sprintf(s__('FeatureLibrary|Learn more about %{title}'), { title: this.item.title });
    },
    pinAriaLabel() {
      return sprintf(s__('FeatureLibrary|Pin %{title}'), { title: this.item.title });
    },
    pinIconName() {
      return this.pinned ? 'thumbtack-solid' : 'thumbtack';
    },
    pinTooltipText() {
      return this.pinned
        ? s__('FeatureLibrary|Unpin from navigation')
        : s__('FeatureLibrary|Pin to navigation');
    },
  },
  methods: {
    // Measured on hover rather than with a ResizeObserver per row.
    checkDescriptionTruncated() {
      const el = this.$refs.description;
      this.descriptionTruncated = Boolean(el) && el.scrollHeight > el.clientHeight;
    },
    onPinClick() {
      this.$emit('pin-toggle', this.item.id, !this.pinned, this.item.title);
    },
    onTitleClick() {
      if (this.isExploreItem) {
        this.$emit('learn-more', this.item.id);
      } else {
        this.$emit('navigate', this.item.id);
      }
    },
    // eslint-disable-next-line vue/no-unused-properties -- invoked externally via this.$refs.searchResultItems in feature_library_modal.vue
    focus() {
      this.$refs.titleLink?.$el?.focus();
    },
  },
  exploreTitleClasses:
    "gl-text-lg gl-leading-24 !gl-no-underline focus-visible:gl-outline-none focus-visible:after:gl-rounded-xl focus-visible:after:gl-content-[''] focus-visible:after:gl-focus-inset",
};
</script>

<template>
  <li
    class="gl-group gl-border gl-relative gl-flex gl-items-start gl-gap-3 gl-rounded-xl gl-p-3 gl-transition-all hover:gl-shadow-sm motion-reduce:gl-transition-none"
    :class="rowClasses"
    @mouseenter="checkDescriptionTruncated"
  >
    <span
      class="gl-border gl-flex gl-h-7 gl-w-7 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-xl gl-transition-background motion-reduce:gl-transition-none"
      :class="
        showPinnedState
          ? 'feature-library-pinned-icon gl-border-transparent'
          : 'gl-border-subtle gl-bg-subtle group-focus-within:gl-bg-strong group-hover:gl-bg-strong'
      "
      data-testid="feature-library-item-icon"
    >
      <gl-icon :name="item.icon" :variant="showPinnedState ? 'current' : 'subtle'" />
    </span>

    <!-- The tooltip sits here because the title link's overlay covers the description. -->
    <div
      v-gl-tooltip.hover="descriptionTooltip"
      class="gl-min-w-0 gl-grow"
      data-testid="feature-library-item-content"
    >
      <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-x-2">
        <gl-link
          ref="titleLink"
          variant="meta"
          :href="titleHref"
          :target="isExploreItem ? '_blank' : null"
          :aria-label="isExploreItem ? learnMoreAriaLabel : null"
          class="gl-font-semibold !gl-text-strong !gl-no-underline gl-stretched-link"
          :class="isExploreItem ? $options.exploreTitleClasses : null"
          data-testid="feature-library-item-title"
          @click="onTitleClick"
        >
          {{ item.title }}
        </gl-link>
        <gl-badge
          v-if="isExploreItem && enhancedLabel"
          variant="info"
          data-testid="feature-library-item-badge"
        >
          {{ enhancedLabel }}
        </gl-badge>
        <gl-badge
          v-if="!isExploreItem && tierLabel"
          variant="tier"
          data-testid="feature-library-item-badge"
        >
          {{ tierLabel }}
        </gl-badge>
      </div>
      <p
        ref="description"
        data-testid="feature-library-item-description"
        class="gl-mb-0 gl-line-clamp-2 gl-text-sm gl-leading-16 gl-text-subtle"
      >
        {{ item.description }}
      </p>
    </div>

    <gl-button
      v-if="showPin"
      v-gl-tooltip.hover="pinTooltipText"
      category="tertiary"
      size="small"
      class="gl-relative gl-z-1 gl-shrink-0"
      :class="{ '!gl-text-subtle hover:!gl-text-default': !pinned }"
      :icon="pinIconName"
      :aria-label="pinAriaLabel"
      :aria-pressed="String(pinned)"
      @click="onPinClick"
    />
  </li>
</template>
