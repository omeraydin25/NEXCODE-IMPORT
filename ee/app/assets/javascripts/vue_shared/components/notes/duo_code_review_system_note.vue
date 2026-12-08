<script>
import { GlAnimatedLoaderIcon, GlAvatar, GlAvatarLink } from '@gitlab/ui';
import { mapState } from 'pinia';
import { noteAgentSession } from '~/ai/agents_utils';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import SafeHtml from '~/vue_shared/directives/safe_html';
import TimelineEntryItem from '~/vue_shared/components/notes/timeline_entry_item.vue';
import NoteHeader from '~/notes/components/note_header.vue';
import { useNotes } from '~/notes/store/legacy_notes';
import AgentActorLine from 'ee/ai/shared/widgets/agent_actor_line.vue';

export default {
  name: 'DuoCodeReviewSystemNote',
  directives: {
    SafeHtml,
  },
  components: {
    GlAnimatedLoaderIcon,
    GlAvatar,
    GlAvatarLink,
    TimelineEntryItem,
    NoteHeader,
    AgentActorLine,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    note: {
      type: Object,
      required: true,
    },
  },
  computed: {
    agentSession() {
      return noteAgentSession(this.glFeatures, {
        presence: this.note.agent_presence,
        action: this.note.agent_session_action,
        failureReason: this.note.agent_session_failure_reason,
      });
    },
    ...mapState(useNotes, ['targetNoteHash']),
    noteAnchorId() {
      return `note_${this.note.id}`;
    },
    isTargetNote() {
      return this.targetNoteHash === this.noteAnchorId;
    },
    isInProgress() {
      // duo_session_status is a snapshot from when the note was created, when the
      // workflow is usually still `created` (enqueued), so both `created` and
      // `running` count as in-progress. A missing status keeps the spinner for
      // notes created before this field existed.
      const status = this.note.duo_session_status;
      return (
        status === undefined || status === null || status === 'running' || status === 'created'
      );
    },
  },
};
</script>

<template>
  <timeline-entry-item :id="noteAnchorId" :class="{ target: isTargetNote }" class="system-note">
    <div
      class="gl-relative gl-float-left gl-flex gl-items-center gl-justify-center gl-rounded-full gl-bg-white"
      :class="{
        'gl-mb-4 gl-ml-5': note.type,
      }"
    >
      <gl-avatar-link
        :href="note.author.path"
        :data-user-id="note.author.id"
        :data-username="note.author.username"
        class="js-user-link"
      >
        <gl-avatar
          :src="note.author.avatar_url"
          :entity-name="note.author.username"
          :alt="note.author.name"
          :size="32"
          data-testid="system-note-avatar"
        />
      </gl-avatar-link>
    </div>
    <div class="gl-ml-7" :class="{ 'gl-h-7': !agentSession }">
      <div class="gl-flex gl-items-center" :class="agentSession ? 'gl-min-h-7' : 'gl-h-full'">
        <gl-animated-loader-icon
          v-if="isInProgress"
          is-on
          class="gl-ml-3 gl-self-center"
          data-testid="duo-loading-icon"
        />
        <note-header
          :author="note.author"
          :note-id="note.id"
          is-system-note
          :is-imported="note.imported"
          :show-spinner="false"
          class="duo-code-review-system-note"
          :class="{ 'gl-min-w-0': agentSession }"
        >
          <span ref="gfm-content" v-safe-html="note.note_html"></span>
          <agent-actor-line
            v-if="agentSession"
            v-bind="agentSession.actorLineProps"
            :with-agent-name="false"
            class="gl-ml-1"
          />
        </note-header>
      </div>
    </div>
  </timeline-entry-item>
</template>
