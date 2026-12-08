<script>
import { GlButton, GlFormInput, GlLoadingIcon } from '@gitlab/ui';
import SafeHtml from '~/vue_shared/directives/safe_html';
import createNoteMutation from 'ee/vulnerabilities/graphql/mutations/note_create.mutation.graphql';
import destroyNoteMutation from 'ee/vulnerabilities/graphql/mutations/note_destroy.mutation.graphql';
import updateNoteMutation from 'ee/vulnerabilities/graphql/mutations/note_update.mutation.graphql';
import EventItem from 'ee/vue_shared/security_reports/components/event_item.vue';
import { createAlert } from '~/alert';
import {
  TYPENAME_NOTE,
  TYPENAME_DISCUSSION,
  TYPENAME_VULNERABILITY,
} from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { __, s__ } from '~/locale';
import HistoryCommentEditor from './history_comment_editor.vue';

export default {
  name: 'HistoryComment',
  components: {
    GlButton,
    GlFormInput,
    GlLoadingIcon,
    EventItem,
    HistoryCommentEditor,
  },

  directives: {
    SafeHtml,
  },

  inject: ['vulnerabilityId'],

  props: {
    comment: {
      type: Object,
      required: false,
      default: undefined,
    },
    discussionId: {
      type: String,
      required: false,
      default: undefined,
    },
    // Renders the comment as its own row on the feed spine instead of as a reply card.
    feedAligned: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['comment-updated'],

  data() {
    return {
      isEditingComment: false,
      isSavingComment: false,
      isDeletingComment: false,
      isConfirmingDeletion: false,
    };
  },

  computed: {
    actionButtons() {
      return [
        {
          iconName: 'pencil',
          onClick: this.showCommentInput,
          title: __('Edit Comment'),
        },
        {
          iconName: 'remove',
          onClick: this.showDeleteConfirmation,
          title: __('Delete Comment'),
        },
      ];
    },
    initialComment() {
      return this.comment?.body;
    },
    newCommentPlaceholder() {
      return this.discussionId
        ? __('Reply…')
        : s__('vulnerability|Add a comment or @mention someone');
    },
    newCommentSaveButtonText() {
      return this.discussionId ? __('Reply') : s__('vulnerability|Add comment');
    },
    newCommentHolderClass() {
      return this.discussionId ? 'discussion-reply-holder gl-pl-5' : 'discussion-reply-holder';
    },
    canEditComment() {
      return this.comment.userPermissions?.adminNote;
    },
    iconClass() {
      return this.feedAligned
        ? 'gl-flex gl-h-6 gl-w-6 gl-items-center gl-justify-center gl-self-start gl-rounded-full gl-bg-strong gl-text-subtle'
        : 'timeline-icon';
    },
    eventItemClass() {
      return this.feedAligned
        ? 'gl-my-5 group-first:gl-mt-0'
        : 'gl-border-t gl-border-subtle gl-p-5';
    },
    noteHtml() {
      return this.isSavingComment ? undefined : this.comment.bodyHtml;
    },
  },

  methods: {
    showCommentInput() {
      this.isEditingComment = true;
    },
    async insertComment(body) {
      const { data } = await this.$apollo.mutate({
        mutation: createNoteMutation,
        variables: {
          noteableId: convertToGraphQLId(TYPENAME_VULNERABILITY, this.vulnerabilityId),
          // Without a discussion ID the note starts its own thread instead of replying.
          discussionId: this.discussionId
            ? convertToGraphQLId(TYPENAME_DISCUSSION, this.discussionId)
            : undefined,
          body,
        },
      });

      const { errors } = data.createNote;

      if (errors?.length > 0) {
        throw errors;
      }
    },
    async updateComment(body) {
      const { data } = await this.$apollo.mutate({
        mutation: updateNoteMutation,
        variables: {
          id: convertToGraphQLId(TYPENAME_NOTE, this.comment.id),
          body,
        },
      });

      const { errors } = data.updateNote;

      if (errors?.length > 0) {
        throw errors;
      }
    },
    async saveComment(body) {
      this.isSavingComment = true;
      const isUpdatingComment = Boolean(this.comment);

      try {
        if (isUpdatingComment) {
          await this.updateComment(body);
        } else {
          await this.insertComment(body);
        }

        this.$emit('comment-updated');
        this.isSavingComment = false;
        this.cancelEditingComment();
      } catch {
        this.isSavingComment = false;

        createAlert({
          message: s__(
            'VulnerabilityManagement|Something went wrong while trying to save the comment. Please try again later.',
          ),
        });
      }
    },
    async deleteComment() {
      this.isDeletingComment = true;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: destroyNoteMutation,
          variables: {
            id: convertToGraphQLId(TYPENAME_NOTE, this.comment.id),
          },
        });

        if (data.errors?.length > 0) {
          throw data.errors;
        }

        this.$emit('comment-updated');
        this.isDeletingComment = false;
      } catch {
        this.isDeletingComment = false;

        createAlert({
          message: s__(
            'VulnerabilityManagement|Something went wrong while trying to delete the comment. Please try again later.',
          ),
        });
      }
    },
    cancelEditingComment() {
      this.isEditingComment = false;
    },
    showDeleteConfirmation() {
      this.isConfirmingDeletion = true;
    },
    cancelDeleteConfirmation() {
      this.isConfirmingDeletion = false;
    },
  },
};
</script>

<template>
  <!-- The reply holder carries no trailing padding: the row rhythm comes from the entry margins. -->
  <history-comment-editor
    v-if="isEditingComment && !comment"
    :class="newCommentHolderClass"
    :initial-comment="initialComment"
    :placeholder="newCommentPlaceholder"
    :save-button-text="newCommentSaveButtonText"
    :is-saving="isSavingComment"
    @save="saveComment"
    @cancel="cancelEditingComment"
  />

  <event-item
    v-else-if="comment"
    :id="comment.id"
    :author="comment.author"
    :created-at="comment.updatedAt"
    :show-action-buttons="canEditComment && !isEditingComment"
    :show-right-slot="isConfirmingDeletion"
    :action-buttons="actionButtons"
    icon-name="comment"
    :icon-class="iconClass"
    :class="eventItemClass"
  >
    <!-- Existing comments edit in place so the author heading and icon stay visible. -->
    <history-comment-editor
      v-if="isEditingComment"
      class="gl-mt-3"
      :initial-comment="initialComment"
      :is-saving="isSavingComment"
      @save="saveComment"
      @cancel="cancelEditingComment"
    />
    <div v-else v-safe-html="noteHtml" class="md">
      <gl-loading-icon size="sm" />
    </div>

    <template #right-content>
      <gl-button
        variant="danger"
        :loading="isDeletingComment"
        data-testid="confirm-delete-button"
        @click="deleteComment"
      >
        {{ __('Delete') }}
      </gl-button>
      <gl-button
        class="gl-ml-3"
        :disabled="isDeletingComment"
        data-testid="cancel-delete-button"
        @click="cancelDeleteConfirmation"
      >
        {{ __('Cancel') }}
      </gl-button>
    </template>
  </event-item>

  <div v-else :class="newCommentHolderClass">
    <gl-form-input
      class="reply-placeholder-input-field"
      :placeholder="newCommentPlaceholder"
      data-testid="add-comment-input"
      @focus="showCommentInput"
    />
  </div>
</template>
