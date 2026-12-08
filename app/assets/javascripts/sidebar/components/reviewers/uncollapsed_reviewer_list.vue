<script>
import {
  GlButton,
  GlTooltipDirective,
  GlIcon,
  GlAnimatedLoaderIcon,
  hideGlTooltip,
} from '@gitlab/ui';
import { TYPE_ISSUE } from '~/issues/constants';
import { __, s__, sprintf } from '~/locale';
import { createAlert } from '~/alert';
import duoCodeReviewLevelMixin from 'ee_else_ce/sidebar/mixins/duo_code_review_level';
import { userTypes } from '../assignees/constants';
import { DUO_CODE_REVIEW_LEVELS } from '../../constants';
import DuoCodeReviewLevelDropdown from './duo_code_review_level_dropdown.vue';
import ReviewerAvatarLink from './reviewer_avatar_link.vue';

const LOADING_STATE = 'loading';
const SUCCESS_STATE = 'success';
const JUST_APPROVED = 'approved';
const DEFAULT_RENDER_COUNT = 8;

const REVIEW_STATE_ICONS = {
  APPROVED: {
    name: 'check-circle',
    iconClass: 'gl-fill-icon-success',
    title: s__('MergeRequest|Reviewer approved changes'),
  },
  REQUESTED_CHANGES: {
    name: 'error',
    iconClass: 'gl-fill-icon-danger',
    title: s__('MergeRequest|Reviewer requested changes'),
  },
  REVIEWED: {
    name: 'comment-lines',
    iconClass: 'gl-fill-icon-info',
    title: s__('MergeRequest|Reviewer commented'),
  },
  UNREVIEWED: {
    name: 'dash-circle',
    iconClass: 'gl-fill-icon-default',
    title: s__('MergeRequest|Awaiting review'),
  },
  REVIEW_STARTED: {
    name: 'comment-dots',
    iconClass: 'gl-fill-icon-default',
    title: s__('MergeRequest|Reviewer started review'),
  },
};

export default {
  name: 'UncollapsedReviewerList',
  i18n: {
    removeReviewer: s__('MergeRequest|Remove reviewer'),
  },
  components: {
    GlButton,
    GlIcon,
    GlAnimatedLoaderIcon,
    DuoCodeReviewLevelDropdown,
    ReviewerAvatarLink,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [duoCodeReviewLevelMixin],
  props: {
    users: {
      type: Array,
      required: true,
    },
    issuableType: {
      type: String,
      required: false,
      default: TYPE_ISSUE,
    },
    isEditable: {
      type: Boolean,
      required: false,
      default: false,
    },
    canRerequest: {
      type: Boolean,
      required: true,
    },
    duoCodeReviewDefaultLevel: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['remove-reviewer', 'request-review'],
  data() {
    return {
      loadingStates: {},
      showLess: true,
    };
  },
  computed: {
    renderShowMoreSection() {
      return this.users.length > DEFAULT_RENDER_COUNT;
    },
    numberOfHiddenUsers() {
      return this.users.length - DEFAULT_RENDER_COUNT;
    },
    hiddenUsersLabel() {
      return sprintf(__('+ %{moreCount} more'), { moreCount: this.numberOfHiddenUsers });
    },
    visibleUsers() {
      return this.showLess ? this.users.slice(0, DEFAULT_RENDER_COUNT) : this.users;
    },
  },
  watch: {
    users: {
      handler(users, previousUsers) {
        this.loadingStates = users.reduce(
          (acc, user) => ({
            ...acc,
            [user.id]: acc[user.id] || null,
          }),
          this.loadingStates,
        );
        if (previousUsers) {
          users.forEach((user) => {
            const userPreviousState = previousUsers.find(({ id }) => id === user.id);
            if (
              userPreviousState &&
              user.mergeRequestInteraction.approved &&
              !userPreviousState.mergeRequestInteraction.approved
            ) {
              this.showApprovalAnimation(user.id);
            }
          });
        }
      },
      immediate: true,
    },
  },
  methods: {
    toggleShowLess() {
      this.showLess = !this.showLess;
    },
    showApprovalAnimation(userId) {
      this.loadingStates[userId] = JUST_APPROVED;

      setTimeout(() => {
        this.loadingStates[userId] = null;
      }, 1500);
    },
    reRequestReview(userId, level) {
      this.loadingStates[userId] = LOADING_STATE;
      hideGlTooltip();
      this.$emit('request-review', { userId, level, callback: this.requestReviewComplete });
    },
    reRequestLevel(user) {
      return this.showDuoCodeReviewLevelChoice(user)
        ? user.mergeRequestInteraction.duoCodeReviewLastLevel
        : null;
    },
    reRequestReviewTitle(user) {
      return (
        DUO_CODE_REVIEW_LEVELS[this.reRequestLevel(user)]?.reRequestReview ||
        __('Re-request review')
      );
    },
    removeReviewer(userId) {
      this.loadingStates[userId] = LOADING_STATE;
      this.$emit('remove-reviewer', {
        userId,
        done: () => this.requestRemovalComplete(userId),
      });
    },
    requestReviewComplete(userId, success, errorMessage) {
      if (success) {
        this.loadingStates[userId] = SUCCESS_STATE;

        setTimeout(() => {
          this.loadingStates[userId] = null;
        }, 1500);
      } else {
        this.loadingStates[userId] = null;

        if (errorMessage) {
          createAlert({ message: errorMessage });
        }
      }
    },
    requestRemovalComplete(userId) {
      delete this.loadingStates[userId];
    },
    reviewStateIcon(user) {
      if (user.mergeRequestInteraction.approved) {
        return {
          ...REVIEW_STATE_ICONS.APPROVED,
          class: [this.loadingStates[user.id] === JUST_APPROVED && 'merge-request-approved-icon'],
        };
      }
      return (
        REVIEW_STATE_ICONS[user.mergeRequestInteraction.reviewState] ||
        REVIEW_STATE_ICONS.UNREVIEWED
      );
    },
    isDuoCodeReviewInProgress(user) {
      return (
        user.type === userTypes.duo_code_review_bot &&
        user.mergeRequestInteraction.reviewState === 'REVIEW_STARTED'
      );
    },
    showDuoCodeReviewLevelChoice(user) {
      return (
        this.duoCodeReviewLevelChoiceEnabled &&
        Boolean(this.duoCodeReviewDefaultLevel) &&
        user.type === userTypes.duo_code_review_bot &&
        this.showRequestReviewButton(user)
      );
    },
    showRequestReviewButton(user) {
      if (this.canRerequest) {
        if (!user.mergeRequestInteraction.approved) {
          if (this.isDuoCodeReviewInProgress(user)) {
            return false;
          }

          return !['UNREVIEWED'].includes(user.mergeRequestInteraction.reviewState);
        }

        return true;
      }

      return false;
    },
  },
  LOADING_STATE,
  SUCCESS_STATE,
};
</script>

<template>
  <div>
    <div
      v-for="(user, index) in visibleUsers"
      :key="user.id"
      :class="{
        'gl-mb-3': index !== visibleUsers.length - 1 || renderShowMoreSection,
      }"
      class="reviewer-grid gl-mr-2 gl-grid gl-items-center"
      data-testid="reviewer"
    >
      <div class="gl-mr-2 gl-flex gl-items-center gl-gap-2" data-css-area="user">
        <reviewer-avatar-link :user="user" :issuable-type="issuableType" class="gl-break-anywhere">
          <div class="gl-ml-3 gl-grid gl-items-center gl-leading-normal">
            {{ user.name }}
          </div>
        </reviewer-avatar-link>
        <duo-code-review-level-dropdown
          v-if="showDuoCodeReviewLevelChoice(user)"
          :last-level="user.mergeRequestInteraction.duoCodeReviewLastLevel"
          :default-level="duoCodeReviewDefaultLevel"
          :disabled="loadingStates[user.id] === $options.LOADING_STATE"
          @select="reRequestReview(user.id, $event)"
        />
      </div>
      <gl-button
        v-if="showRequestReviewButton(user)"
        v-gl-tooltip.left
        :title="reRequestReviewTitle(user)"
        :aria-label="reRequestReviewTitle(user)"
        :loading="loadingStates[user.id] === $options.LOADING_STATE"
        class="gl-float-right gl-mr-2 !gl-text-subtle"
        size="small"
        icon="redo"
        category="tertiary"
        data-testid="re-request-button"
        @click="reRequestReview(user.id, reRequestLevel(user))"
      />
      <span
        v-gl-tooltip.top
        :title="reviewStateIcon(user).title"
        class="gl-float-right gl-my-2 gl-ml-auto gl-shrink-0"
        :class="reviewStateIcon(user).class"
        data-testid="reviewer-state-icon-parent"
      >
        <gl-animated-loader-icon v-if="isDuoCodeReviewInProgress(user)" is-on />
        <gl-icon
          v-else
          :size="reviewStateIcon(user).size || 16"
          :name="reviewStateIcon(user).name"
          :class="reviewStateIcon(user).iconClass"
          :aria-label="reviewStateIcon(user).title"
          data-testid="reviewer-state-icon"
        />
      </span>
      <span v-if="isEditable" class="gl-inline-flex gl-h-6 gl-w-6">
        <gl-button
          v-gl-tooltip.top
          :title="$options.i18n.removeReviewer"
          :aria-label="$options.i18n.removeReviewer"
          :loading="loadingStates[user.id] === $options.LOADING_STATE"
          class="gl-float-right gl-ml-2 !gl-text-subtle"
          size="small"
          icon="close"
          category="tertiary"
          data-testid="remove-request-button"
          @click="removeReviewer(user.id)"
        />
      </span>
    </div>
    <div v-if="renderShowMoreSection" data-testid="user-list-more">
      <gl-button
        category="tertiary"
        size="small"
        data-testid="user-list-more-button"
        @click="toggleShowLess"
      >
        <template v-if="showLess">{{ hiddenUsersLabel }}</template>
        <template v-else>{{ __('- show less') }}</template>
      </gl-button>
    </div>
  </div>
</template>
