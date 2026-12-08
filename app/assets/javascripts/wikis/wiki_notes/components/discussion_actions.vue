<script>
import ResolveDiscussionButton from '~/notes/components/resolve_discussion_button.vue';
import DiscussionReplyPlaceholder from '~/notes/components/discussion_reply_placeholder.vue';
import { __ } from '~/locale';
import discussionToggleResolveMutation from '../graphql/discussion_toggle_resolve.mutation.graphql';

export default {
  name: 'DiscussionActions',
  components: {
    DiscussionReplyPlaceholder,
    ResolveDiscussionButton,
  },
  props: {
    discussionId: {
      type: String,
      required: true,
    },
    showResolveButton: {
      type: Boolean,
      required: false,
      default: false,
    },
    isResolved: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['show-reply-form'],
  data() {
    return {
      loading: false,
    };
  },
  computed: {
    toggleResolveBtnLabel() {
      return this.isResolved ? __('Reopen thread') : __('Resolve thread');
    },
  },
  methods: {
    async onToggleResolve() {
      this.loading = true;
      try {
        await this.$apollo.mutate({
          mutation: discussionToggleResolveMutation,
          variables: {
            id: this.discussionId,
            resolve: !this.isResolved,
          },
        });
      } finally {
        this.loading = false;
      }
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-wrap gl-gap-4">
    <discussion-reply-placeholder
      class="!gl-mb-0 gl-min-w-0 gl-grow gl-basis-15"
      @focus="$emit('show-reply-form')"
    />

    <resolve-discussion-button
      v-if="showResolveButton"
      :is-resolving="loading"
      :button-title="toggleResolveBtnLabel"
      class="!gl-m-0"
      @on-click="onToggleResolve"
    />
  </div>
</template>
