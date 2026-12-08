<script>
import { GlIcon, GlLink, GlSprintf } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import UserAvatarImage from '~/vue_shared/components/user_avatar/user_avatar_image.vue';
import { hasSource, sourceOf } from './source';

const RECORD_KEYS = ['createdBy', 'project', 'gitCommitSha', 'job'];

export default {
  name: 'ArtifactRegistrySourceBlock',
  components: {
    GlIcon,
    GlLink,
    GlSprintf,
    UserAvatarImage,
  },
  props: {
    record: {
      type: Object,
      required: true,
      validator: (record) => RECORD_KEYS.every((key) => key in record),
    },
    showAvatar: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    hasSource() {
      return hasSource(this.record);
    },
    source() {
      return sourceOf(this.record);
    },
    jobLabel() {
      return sprintf(s__('ArtifactRegistry|Job #%{id}'), { id: this.source.job?.id });
    },
  },
};
</script>

<template>
  <div v-if="hasSource" class="gl-flex gl-flex-col gl-items-end gl-gap-3 @md/panel:gl-items-start">
    <span
      v-if="source.ref || source.sha"
      class="gl-flex gl-flex-wrap gl-items-center gl-justify-end gl-gap-2 @md/panel:gl-justify-start"
      data-testid="source-commit-line"
    >
      <span v-if="source.ref" class="gl-flex gl-min-w-0 gl-items-center gl-gap-2">
        <gl-icon name="merge-request" />
        <gl-link
          v-if="source.refPath"
          :href="source.refPath"
          class="gl-wrap-anywhere"
          data-testid="source-ref"
          >{{ source.ref }}</gl-link
        >
        <span v-else class="gl-wrap-anywhere" data-testid="source-ref">{{ source.ref }}</span>
      </span>

      <span v-if="source.sha" class="gl-flex gl-items-center gl-gap-2">
        <gl-icon name="commit" />
        <gl-link v-if="source.commitPath" :href="source.commitPath" data-testid="source-commit">{{
          source.sha
        }}</gl-link>
        <span v-else data-testid="source-commit">{{ source.sha }}</span>
      </span>
    </span>

    <span
      v-if="source.project || source.job"
      class="gl-flex gl-flex-wrap gl-items-center gl-justify-end gl-gap-2 @md/panel:gl-justify-start"
      data-testid="source-project-line"
    >
      <gl-link
        v-if="source.project"
        :href="source.project.webPath"
        class="gl-wrap-anywhere"
        data-testid="source-project"
        >{{ source.project.name }}</gl-link
      >

      <span v-if="source.job" class="gl-flex gl-items-center gl-gap-2">
        <gl-icon name="job" />
        <gl-link :href="source.job.webPath" :aria-label="jobLabel" data-testid="source-job"
          >#{{ source.job.id }}</gl-link
        >
      </span>
    </span>

    <span
      v-if="source.publisher"
      class="gl-flex gl-flex-wrap gl-items-center gl-justify-end gl-gap-1 @md/panel:gl-justify-start"
      data-testid="source-publisher"
    >
      <gl-sprintf :message="s__('ArtifactRegistry|Created by %{author}')">
        <template #author>
          <span class="gl-inline-flex gl-items-center gl-gap-2">
            <user-avatar-image
              v-if="showAvatar"
              :img-src="source.publisher.avatarUrl"
              img-alt=""
              :size="16"
            />
            {{ source.publisher.name }}
          </span>
        </template>
      </gl-sprintf>
    </span>
  </div>
</template>
