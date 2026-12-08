<script>
import { GlTooltip, GlTooltipDirective } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __, sprintf } from '~/locale';
import UserAvatarLink from '~/vue_shared/components/user_avatar/user_avatar_link.vue';

export default {
  name: 'IssueAssignees',
  components: {
    GlTooltip,
    UserAvatarLink,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    assignees: {
      type: Array,
      required: true,
    },
    iconSize: {
      type: Number,
      required: false,
      default: 24,
    },
    imgCssClasses: {
      type: String,
      required: false,
      default: '',
    },
    maxVisible: {
      type: Number,
      required: false,
      default: 3,
    },
  },
  data() {
    return {
      maxAssignees: 99,
      tooltipTargetPrefix: uniqueId('assignee-link-'),
    };
  },
  computed: {
    assigneesToShow() {
      const numShownAssignees = this.assignees.length - this.numHiddenAssignees;
      return this.assignees.slice(0, numShownAssignees);
    },
    assigneesCounterTooltip() {
      return sprintf(__('%{count} more assignees'), { count: this.numHiddenAssignees });
    },
    numHiddenAssignees() {
      if (this.assignees.length > this.maxVisible) {
        return this.assignees.length - this.maxVisible + 1;
      }
      return 0;
    },
    assigneeCounterLabel() {
      if (this.numHiddenAssignees > this.maxAssignees) {
        return `${this.maxAssignees}+`;
      }

      return `+${this.numHiddenAssignees}`;
    },
    assigneesCounterAriaLabel() {
      if (this.numHiddenAssignees > this.maxAssignees) {
        return sprintf(__('%{count} more assignees'), { count: this.assigneeCounterLabel });
      }

      return this.assigneesCounterTooltip;
    },
  },
  methods: {
    tooltipTargetId(id) {
      return `${this.tooltipTargetPrefix}-${id}`;
    },
    avatarUrlTitle(assignee) {
      return sprintf(__('Assigned to %{assigneeName}'), {
        assigneeName: assignee.name,
      });
    },
    // This method is for backward compat
    // since Graph query would return camelCase
    // props while Rails would return snake_case
    assigneeHref(assignee) {
      return assignee.web_path || assignee.webPath;
    },
    avatarUrl(assignee) {
      return assignee.avatar_url || assignee.avatarUrl;
    },
  },
};
</script>
<template>
  <div>
    <template v-for="assignee in assigneesToShow">
      <user-avatar-link
        :id="tooltipTargetId(assignee.id)"
        :key="assignee.id"
        :link-href="assigneeHref(assignee)"
        :img-alt="avatarUrlTitle(assignee)"
        :img-css-classes="imgCssClasses"
        img-css-wrapper-classes="gl-inline-flex"
        :img-src="avatarUrl(assignee)"
        :img-size="iconSize"
        class="js-no-trigger author-link"
        data-testid="assignee-link"
      />
      <gl-tooltip
        :key="`tooltip-${tooltipTargetId(assignee.id)}`"
        :target="tooltipTargetId(assignee.id)"
        placement="bottom"
      >
        <span class="js-assignee-tooltip">
          <span class="gl-block gl-font-bold">{{ s__('Label|Assignee') }}</span>
          {{ assignee.name }}
          <span v-if="assignee.username">@{{ assignee.username }}</span>
        </span>
      </gl-tooltip>
    </template>
    <button
      v-if="numHiddenAssignees > 0"
      v-gl-tooltip.bottom
      type="button"
      :title="assigneesCounterTooltip"
      :aria-label="assigneesCounterAriaLabel"
      class="avatar-counter gl-p-0 focus-visible:gl-focus"
      data-testid="avatar-counter-content"
    >
      {{ assigneeCounterLabel }}
    </button>
  </div>
</template>
