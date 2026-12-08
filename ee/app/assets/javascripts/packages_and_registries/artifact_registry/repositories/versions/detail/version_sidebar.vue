<script>
import { GlBadge, GlIcon } from '@gitlab/ui';
import {
  REPOSITORY_DETAIL_ROUTE_NAME,
  REPOSITORY_KIND_LABELS,
  REPOSITORY_KIND_REMOTE,
} from 'ee/packages_and_registries/artifact_registry/constants';
import { humanSize } from 'ee/packages_and_registries/artifact_registry/utils';
import { localeDateFormat, newDate } from '~/lib/utils/datetime_utility';
import SourceBlock from '../source_block.vue';
import { hasSource } from '../source';

export default {
  name: 'ArtifactRegistryVersionSidebar',
  components: {
    GlBadge,
    GlIcon,
    SourceBlock,
  },
  props: {
    repository: {
      type: Object,
      required: true,
    },
    version: {
      type: Object,
      required: true,
    },
  },
  computed: {
    kindLabel() {
      return REPOSITORY_KIND_LABELS[this.repository.kind];
    },
    repositoryRoute() {
      return { name: REPOSITORY_DETAIL_ROUTE_NAME, params: { id: this.repository.name } };
    },
    // A remote repository never writes a size, so its stored zero is a placeholder, not a fact.
    // A hosted zero is real, so it still renders as "0 B".
    rendersSize() {
      const { sizeBytes } = this.version;

      return (
        sizeBytes != null &&
        Number.isFinite(Number(sizeBytes)) &&
        this.repository.kind !== REPOSITORY_KIND_REMOTE
      );
    },
    size() {
      return humanSize(this.version.sizeBytes);
    },
    publishedDate() {
      const createdAt = newDate(this.version.createdAt);

      return createdAt ? localeDateFormat.asDate.format(createdAt) : null;
    },
    hasSource() {
      return hasSource(this.version);
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-5">
    <div
      class="gl-border-t gl-flex gl-flex-col gl-gap-3 gl-pt-5 first:gl-border-t-0 first:gl-pt-0"
      data-testid="version-repository"
    >
      <h2 class="gl-heading-5 gl-mb-0">{{ s__('ArtifactRegistry|Repository') }}</h2>

      <p class="gl-mb-0 gl-flex gl-flex-wrap gl-items-center gl-gap-2">
        <router-link :to="repositoryRoute" class="gl-wrap-anywhere">{{
          repository.name
        }}</router-link>
        <gl-badge>{{ kindLabel }}</gl-badge>
      </p>
    </div>

    <div
      v-if="rendersSize"
      class="gl-border-t gl-flex gl-items-center gl-gap-4 gl-pt-5 first:gl-border-t-0 first:gl-pt-0"
      data-testid="version-size"
    >
      <gl-icon name="archive" variant="subtle" />
      <span class="gl-font-bold">{{ size }}</span>
      <span class="gl-text-subtle">{{ s__('ArtifactRegistry|Size') }}</span>
    </div>

    <div
      class="gl-border-t gl-flex gl-flex-col gl-gap-3 gl-pt-5 first:gl-border-t-0 first:gl-pt-0"
      data-testid="version-published"
    >
      <h2 class="gl-heading-5 gl-mb-0">{{ s__('ArtifactRegistry|Published') }}</h2>

      <p v-if="publishedDate" class="gl-mb-0">{{ publishedDate }}</p>

      <p v-else class="gl-mb-0 gl-text-subtle" data-testid="version-published-unknown">
        {{ s__('ArtifactRegistry|Unknown') }}
      </p>
    </div>

    <div
      v-if="hasSource"
      class="gl-border-t gl-flex gl-flex-col gl-gap-3 gl-pt-5 first:gl-border-t-0 first:gl-pt-0"
      data-testid="version-source"
    >
      <h2 class="gl-heading-5 gl-mb-0">{{ s__('ArtifactRegistry|Source') }}</h2>

      <source-block :record="version" show-avatar />
    </div>
  </div>
</template>
