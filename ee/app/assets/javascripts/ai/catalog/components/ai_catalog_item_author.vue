<script>
import { GlAvatar, GlAvatarLink, GlIcon } from '@gitlab/ui';
import { __ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { isGitLabMaintainedItem } from 'ee/ai/catalog/utils';

export default {
  name: 'AiCatalogItemAuthor',
  components: {
    GlAvatar,
    GlAvatarLink,
    GlIcon,
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
    version: {
      type: Object,
      required: false,
      default: null,
    },
  },
  computed: {
    isGitLabMaintained() {
      return isGitLabMaintainedItem(this.item);
    },
    name() {
      if (this.isGitLabMaintained) return __('GitLab');

      return this.version?.createdBy?.name ?? this.version?.authorName ?? __('Unknown');
    },
    user() {
      if (this.isGitLabMaintained) return null;

      return this.version?.createdBy ?? null;
    },
  },
  methods: {
    getIdFromGraphQLId,
  },
};
</script>

<template>
  <gl-avatar-link
    v-if="user"
    class="js-user-link gl-inline-flex gl-items-start gl-gap-2"
    :data-user-id="getIdFromGraphQLId(user.id)"
    :data-username="user.username"
    :href="user.webPath"
  >
    <gl-avatar
      :src="user.avatarUrl"
      :entity-name="name"
      :size="16"
      :alt="''"
      class="gl-mt-1 gl-shrink-0"
    />
    <span class="gl-min-w-0 gl-break-words">{{ name }}</span>
  </gl-avatar-link>
  <span v-else-if="isGitLabMaintained" class="gl-inline-flex gl-items-start gl-gap-2">
    <gl-icon name="tanuki-verified" variant="subtle" class="gl-mt-1 gl-shrink-0" />
    <span>{{ name }}</span>
  </span>
  <span v-else class="gl-break-words">{{ name }}</span>
</template>
