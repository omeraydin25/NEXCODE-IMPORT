<script>
import { GlIcon, GlLink, GlSkeletonLoader, GlTruncate } from '@gitlab/ui';
import defaultAvatarUrl from 'images/no_avatar.png';
import { commitAuthor, commitCommitter } from '~/commit/utils/attribution';
import CommitAttribution, { LAYOUT_STACKED } from './commit_attribution.vue';
import CommitSessionRow from './commit_session_row.vue';

export default {
  name: 'CommitPopoverContent',
  components: {
    CommitAttribution,
    CommitSessionRow,
    GlIcon,
    GlLink,
    GlSkeletonLoader,
    GlTruncate,
  },
  props: {
    commit: {
      type: Object,
      required: true,
    },
    projectPath: {
      type: String,
      required: true,
    },
    showProjectPath: {
      type: Boolean,
      required: false,
      default: true,
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    trackingLabel: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    author() {
      const avatarUrl =
        this.commit.author?.avatarUrl || this.commit.authorGravatar || defaultAvatarUrl;
      // Popovers link only the title and the session, not people.
      return { ...commitAuthor(this.commit), avatarUrl, webPath: undefined };
    },
    committer() {
      return commitCommitter(this.commit);
    },
  },
  LAYOUT_STACKED,
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-4" data-testid="commit-popover-content">
    <div class="gl-flex gl-gap-3">
      <gl-icon name="commit" variant="subtle" class="gl-shrink-0" />
      <div v-if="loading" class="gl-flex gl-w-full gl-flex-col gl-gap-2">
        <gl-skeleton-loader :height="36" :width="336" preserve-aspect-ratio="none">
          <rect y="3" width="336" height="10" rx="4" />
          <rect y="24" width="80" height="8" rx="2" />
        </gl-skeleton-loader>
      </div>
      <div v-else class="gl-flex gl-min-w-0 gl-flex-col gl-gap-2">
        <gl-link
          :href="commit.webPath"
          class="gl-flex gl-text-default hover:gl-text-default"
          data-testid="commit-title-link"
        >
          <gl-truncate :text="commit.title" :lines="2" class="gl-heading-scale-200 !gl-my-0" />
        </gl-link>
        <span
          class="gl-flex gl-min-w-0 gl-leading-16 gl-text-subtle"
          data-testid="commit-reference"
        >
          <template v-if="showProjectPath">
            <gl-truncate :text="projectPath" with-tooltip class="gl-min-w-0" />
            <span class="gl-shrink-0">@</span>
          </template>
          <span
            class="gl-shrink-0 gl-font-monospace"
            :class="{ 'gl-font-bold': showProjectPath }"
            data-testid="commit-short-sha"
            >{{ commit.shortId }}</span
          >
        </span>
      </div>
    </div>

    <hr class="gl-m-0" />

    <gl-skeleton-loader v-if="loading" :height="40" :width="360">
      <circle cx="8" cy="8" r="8" />
      <rect x="24" y="4" width="240" height="8" rx="2" />
      <circle cx="8" cy="32" r="8" />
      <rect x="24" y="28" width="160" height="8" rx="2" />
    </gl-skeleton-loader>
    <div v-else class="gl-flex gl-flex-col gl-gap-3 gl-leading-16">
      <commit-attribution
        :author="author"
        :committer="committer"
        :layout="$options.LAYOUT_STACKED"
      />
      <commit-session-row
        :sessions="commit.agentSessions"
        :commit-sha="commit.shortId"
        :tracking-label="trackingLabel"
        class="gl-flex"
      />
    </div>
  </div>
</template>
