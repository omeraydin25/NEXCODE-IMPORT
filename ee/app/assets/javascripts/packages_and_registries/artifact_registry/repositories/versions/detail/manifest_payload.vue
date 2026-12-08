<script>
import { GlAlert, GlSkeletonLoader } from '@gitlab/ui';
import { fetchPolicies } from '~/lib/graphql';
import CodeBlock from '~/vue_shared/components/code_block.vue';
import SimpleCopyButton from '~/vue_shared/components/simple_copy_button.vue';
import { MANIFEST_PAYLOAD_CANNOT_DISPLAY } from '../../../constants';
import getManifestPayloadQuery from '../../../graphql/queries/get_manifest_payload.query.graphql';
import {
  formatManifestPayload,
  labelInvisibleCharacters,
  namespaceStateMessage,
} from '../../../utils';

export default {
  name: 'ArtifactRegistryManifestPayload',
  components: {
    CodeBlock,
    GlAlert,
    GlSkeletonLoader,
    SimpleCopyButton,
  },
  inject: ['organizationGid'],
  props: {
    name: {
      type: String,
      required: true,
    },
    artifactId: {
      type: String,
      required: true,
    },
    digest: {
      type: String,
      required: true,
    },
  },
  emits: ['status-changed'],
  data() {
    return {
      manifest: undefined,
      hasError: false,
      namespaceStateMessage: null,
    };
  },
  apollo: {
    manifest: {
      query: getManifestPayloadQuery,
      // A digest names fixed bytes, so a cached payload stays right. A null payload is cached too and
      // stays until a reload; only a failed read, which the default error policy keeps out, reads again.
      fetchPolicy: fetchPolicies.CACHE_FIRST,
      variables() {
        return {
          organizationId: this.organizationGid,
          name: this.name,
          artifactId: this.artifactId,
          digest: this.digest,
        };
      },
      update: ({ organization }) => organization?.artifactRegistryRepository?.manifest ?? null,
      // Not redundant with `error` below: this query sets no `errorPolicy`, so vue-apollo calls
      // `result` on failure too. Clearing unconditionally here would drop the alert.
      result({ error }) {
        this.hasError = Boolean(error);
        this.namespaceStateMessage = namespaceStateMessage(error);
      },
      error(error) {
        this.hasError = true;
        this.namespaceStateMessage = namespaceStateMessage(error);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.manifest.loading;
    },
    payload() {
      return this.manifest?.payload;
    },
    hasPayload() {
      return typeof this.payload === 'string';
    },
    // A manifest that resolved null is the page's not-found state, which the page renders.
    cannotDisplay() {
      return !this.isLoading && !this.hasError && Boolean(this.manifest) && !this.hasPayload;
    },
    // Labelled after formatting, so a control the payload wrote as an escape, which the parse
    // decodes, is labelled too.
    displayedPayload() {
      return this.hasPayload ? labelInvisibleCharacters(formatManifestPayload(this.payload)) : '';
    },
  },
  // Watched from `mounted`: vue-apollo registers the query in `created`, after declared
  // watchers first run, so a declared watcher would throw once and never run again.
  mounted() {
    this.$watch(
      () => ({
        isLoading: this.isLoading,
        hasError: this.hasError,
        cannotDisplay: this.cannotDisplay,
      }),
      (status) => this.$emit('status-changed', status),
      { immediate: true },
    );
  },
  maxHeight: '32rem',
  MANIFEST_PAYLOAD_CANNOT_DISPLAY,
};
</script>

<template>
  <div>
    <gl-skeleton-loader v-if="isLoading" :lines="3" data-testid="manifest-payload-skeleton" />

    <!-- An error too, so the page's live region stays empty: the info alert announces itself. -->
    <gl-alert
      v-else-if="namespaceStateMessage"
      variant="info"
      :dismissible="false"
      data-testid="manifest-payload-namespace-state"
    >
      {{ namespaceStateMessage }}
    </gl-alert>

    <gl-alert
      v-else-if="hasError"
      variant="danger"
      :dismissible="false"
      data-testid="manifest-payload-error"
    >
      {{ s__('ArtifactRegistry|Failed to load the manifest payload.') }}
    </gl-alert>

    <p v-else-if="cannotDisplay" class="gl-mb-0" data-testid="manifest-payload-cannot-display">
      {{ $options.MANIFEST_PAYLOAD_CANNOT_DISPLAY }}
    </p>

    <!-- The copy button sits in a strip above the scrolling block, so it never covers the scrollbar. -->
    <div
      v-else-if="hasPayload"
      class="gl-overflow-hidden gl-rounded-lg gl-border-1 gl-border-solid gl-border-default gl-bg-subtle"
    >
      <div class="gl-flex gl-justify-end gl-px-3 gl-pt-3">
        <simple-copy-button
          :text="payload"
          :title="s__('ArtifactRegistry|Copy manifest')"
          size="small"
        />
      </div>
      <code-block
        :code="displayedPayload"
        :max-height="$options.maxHeight"
        role="region"
        tabindex="0"
        :aria-label="s__('ArtifactRegistry|Manifest payload')"
        class="gl-mb-0 !gl-rounded-none !gl-bg-subtle gl-p-3 gl-pt-2 gl-leading-20 focus-visible:gl-focus-inset"
        data-testid="manifest-payload"
      />
    </div>
  </div>
</template>
