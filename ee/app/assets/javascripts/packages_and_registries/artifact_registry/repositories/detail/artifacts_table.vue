<script>
import {
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlLoadingIcon,
  GlTable,
  GlToastMixin,
} from '@gitlab/ui';
import {
  ARTIFACTS_TABLE_FIELDS,
  ARTIFACT_VERSIONS_ROUTE_NAME,
  REPOSITORY_KIND_HOSTED,
  REPOSITORY_KIND_REMOTE,
  REPOSITORY_PERMISSION_DELETE_ARTIFACT,
} from 'ee/packages_and_registries/artifact_registry/constants';
import getRepositoryDetailQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_detail.query.graphql';
import getRepositoryImagesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_images.query.graphql';
import getRepositoryPackagesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_packages.query.graphql';
import getRepositoryStatisticsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_statistics.query.graphql';
import deleteArtifactMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/delete_artifact.mutation.graphql';
import { executeDeleteMutation } from 'ee/packages_and_registries/artifact_registry/graphql/utils/delete_mutation';
import { permissionAllows } from 'ee/packages_and_registries/artifact_registry/graphql/utils/permissions';
import {
  artifactActionsToggleText,
  artifactDeleteLabel,
  artifactDeletionScheduledMessage,
  artifactDisplayName,
  isContainerFormat,
} from 'ee/packages_and_registries/artifact_registry/utils';
import { formatNumber, s__ } from '~/locale';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import DeleteArtifactModal from '../components/delete_artifact_modal.vue';

export default {
  name: 'ArtifactRegistryArtifactsTable',
  components: {
    ClipboardButton,
    DeleteArtifactModal,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlLoadingIcon,
    GlTable,
    TimeAgoTooltip,
  },
  mixins: [GlToastMixin],
  inject: {
    isRegistryReadOnly: { default: false },
  },
  props: {
    artifacts: {
      type: Array,
      required: true,
    },
    format: {
      type: String,
      required: true,
    },
    kind: {
      type: String,
      required: true,
    },
    name: {
      type: String,
      required: true,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  data() {
    return {
      artifactToDelete: null,
      pendingDeletionIds: [],
    };
  },
  computed: {
    fields() {
      return ARTIFACTS_TABLE_FIELDS[this.kind]?.[this.format] ?? [];
    },
    isNavigable() {
      return this.isHosted;
    },
    isRemote() {
      return this.kind === REPOSITORY_KIND_REMOTE;
    },
    isHosted() {
      return this.kind === REPOSITORY_KIND_HOSTED;
    },
    isContainer() {
      return isContainerFormat(this.format);
    },
    canDelete() {
      return (
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, REPOSITORY_PERMISSION_DELETE_ARTIFACT)
      );
    },
    copyNameTitle() {
      const { copyImageName, copyPackageName } = this.$options.i18n;

      return this.isContainer ? copyImageName : copyPackageName;
    },
    artifactConnectionQuery() {
      return this.isContainer ? getRepositoryImagesQuery : getRepositoryPackagesQuery;
    },
    scheduledMessage() {
      return artifactDeletionScheduledMessage(this.format);
    },
  },
  methods: {
    artifactName(artifact) {
      return artifactDisplayName(artifact, this.format);
    },
    versionsRoute(artifact) {
      return {
        name: ARTIFACT_VERSIONS_ROUTE_NAME,
        params: { id: this.name, artifactId: artifact.id },
      };
    },
    versions(versionsCount) {
      return formatNumber(versionsCount ?? 0);
    },
    toggleText(artifact) {
      return artifactActionsToggleText(artifact, this.format);
    },
    isPendingDeletion(artifact) {
      return this.pendingDeletionIds.includes(artifact.id);
    },
    dropdownRef(artifact) {
      return `actions-${artifact.id}`;
    },
    clearCacheItem(artifact) {
      return {
        text: this.$options.i18n.clearCache,
        variant: 'danger',
        action: () => this.clearCache(artifact),
      };
    },
    deleteItem(artifact) {
      return {
        text: artifactDeleteLabel(this.format),
        variant: 'danger',
        action: () => {
          this.artifactToDelete = artifact;
        },
      };
    },
    refetchStatistics() {
      this.$apollo
        .getClient()
        .refetchQueries({ include: [getRepositoryStatisticsQuery] })
        .catch(() => {});
    },
    async clearCache(artifact) {
      if (this.isPendingDeletion(artifact)) return;

      try {
        await this.deleteArtifact(artifact, this.$options.i18n.cacheEntryScheduled);
      } finally {
        this.closeDropdown(artifact);
      }
    },
    closeDropdown(artifact) {
      this.$refs[this.dropdownRef(artifact)]?.closeAndFocus();
    },
    async deleteArtifact(artifact, successMessage) {
      if (this.isPendingDeletion(artifact)) return;

      this.pendingDeletionIds.push(artifact.id);

      try {
        const succeeded = await executeDeleteMutation(this.$apollo, {
          mutation: deleteArtifactMutation,
          input: { name: this.name, id: artifact.id },
          refetchOnAccept: [getRepositoryDetailQuery, this.artifactConnectionQuery],
        });

        if (succeeded) this.$toast.show(successMessage);
        if (succeeded && this.isHosted) this.refetchStatistics();
      } finally {
        this.pendingDeletionIds = this.pendingDeletionIds.filter((id) => id !== artifact.id);
      }
    },
  },
  i18n: {
    clearCache: s__('ArtifactRegistry|Clear cache'),
    copyImageName: s__('ArtifactRegistry|Copy image name'),
    copyPackageName: s__('ArtifactRegistry|Copy package name'),
    cacheEntryScheduled: s__('ArtifactRegistry|Cache entry successfully scheduled for deletion.'),
  },
};
</script>

<template>
  <div>
    <gl-table :fields="fields" :items="artifacts" primary-key="id" stacked="sm">
      <template #cell(name)="{ item }">
        <router-link
          v-if="isNavigable"
          :to="versionsRoute(item)"
          class="gl-font-semibold gl-text-default gl-wrap-anywhere"
          data-testid="artifact-name"
          >{{ artifactName(item) }}</router-link
        >
        <span
          v-else
          class="gl-font-semibold gl-text-default gl-wrap-anywhere"
          data-testid="artifact-name"
          >{{ artifactName(item) }}</span
        >
      </template>

      <template #cell(versionsCount)="{ item }">
        <span data-testid="artifact-versions">{{ versions(item.versionsCount) }}</span>
      </template>

      <template #cell(lastDownloadedAt)="{ item }">
        <time-ago-tooltip v-if="item.lastDownloadedAt" :time="item.lastDownloadedAt" />
      </template>

      <template #cell(actions)="{ item }">
        <clipboard-button :text="artifactName(item)" :title="copyNameTitle" category="tertiary" />
        <gl-disclosure-dropdown
          v-if="canDelete"
          :ref="dropdownRef(item)"
          icon="ellipsis_v"
          :toggle-text="toggleText(item)"
          :loading="!isRemote && isPendingDeletion(item)"
          :auto-close="!isRemote"
          text-sr-only
          category="tertiary"
          no-caret
          placement="bottom-end"
          data-testid="artifact-actions"
        >
          <gl-disclosure-dropdown-item
            v-if="isRemote"
            :item="clearCacheItem(item)"
            data-testid="clear-cache"
          >
            <template #list-item>
              <gl-loading-icon v-if="isPendingDeletion(item)" class="gl-mr-2" inline />
              {{ $options.i18n.clearCache }}
            </template>
          </gl-disclosure-dropdown-item>
          <gl-disclosure-dropdown-item
            v-else
            :item="deleteItem(item)"
            data-testid="delete-artifact"
          />
        </gl-disclosure-dropdown>
      </template>
    </gl-table>

    <delete-artifact-modal
      v-if="!isRemote"
      v-model="artifactToDelete"
      :format="format"
      @confirm="deleteArtifact($event, scheduledMessage)"
    />
  </div>
</template>
