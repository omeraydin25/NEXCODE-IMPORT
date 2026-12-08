<script>
import { GlTruncateText, GlSprintf, GlIcon } from '@gitlab/ui';
import SafeHtml from '~/vue_shared/directives/safe_html';
import { SHORT_DATE_FORMAT } from '~/vue_shared/constants';
import { formatDate, newDate } from '~/lib/utils/datetime_utility';

export default {
  name: 'ListItemDescription',
  truncateTextToggleButtonProps: { class: '!gl-text-sm' },
  components: {
    GlTruncateText,
    GlSprintf,
    GlIcon,
  },
  directives: {
    SafeHtml,
  },
  inheritAttrs: false,
  props: {
    resource: {
      type: Object,
      required: true,
    },
  },
  computed: {
    description() {
      return this.resource.description;
    },
    descriptionHtml() {
      return this.resource.descriptionHtml;
    },
    isPendingDeletion() {
      return Boolean(this.resource.markedForDeletion) && !this.resource.isSelfDeletionInProgress;
    },
    formattedDate() {
      return formatDate(newDate(this.resource.permanentDeletionDate), SHORT_DATE_FORMAT);
    },
    showDescription() {
      return (this.description || this.descriptionHtml) && !this.resource.archived;
    },
  },
};
</script>

<template>
  <div v-if="isPendingDeletion" class="md gl-mt-2 gl-text-sm gl-text-subtle">
    <gl-icon name="calendar" />
    <gl-sprintf :message="s__('ResourceListItem|Scheduled for deletion on %{date}')">
      <template #date>
        {{ formattedDate }}
      </template>
    </gl-sprintf>
  </div>
  <gl-truncate-text
    v-else-if="showDescription"
    :lines="2"
    :mobile-lines="2"
    :show-more-text="__('Show more')"
    :show-less-text="__('Show less')"
    :toggle-button-props="$options.truncateTextToggleButtonProps"
    class="gl-mt-2 gl-max-w-88"
  >
    <div
      v-if="descriptionHtml"
      v-safe-html="descriptionHtml"
      v-bind="$attrs"
      class="md md-child-content-text-subtle gl-text-sm"
      data-testid="description-html"
    ></div>
    <div
      v-else-if="description"
      v-bind="$attrs"
      class="md md-child-content-text-subtle gl-text-sm"
      data-testid="description"
    >
      {{ description }}
    </div>
  </gl-truncate-text>
</template>
