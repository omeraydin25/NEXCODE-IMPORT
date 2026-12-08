<script>
import {
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlLoadingIcon,
  GlToastMixin,
} from '@gitlab/ui';
import { createAlert } from '~/alert';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import { __, s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  REPOSITORY_KIND_REMOTE,
  REPOSITORY_PERMISSION_DELETE_ARTIFACT,
  REPOSITORY_PERMISSION_DELETE_REPOSITORY,
  REPOSITORY_PERMISSION_READ_ROLE_ASSIGNMENT,
} from 'ee/packages_and_registries/artifact_registry/constants';
import clearRepositoryCacheMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/clear_repository_cache.mutation.graphql';
import getRepositoryDetailQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_detail.query.graphql';
import getRepositoryImagesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_images.query.graphql';
import getRepositoryPackagesQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_packages.query.graphql';
import { permissionAllows } from 'ee/packages_and_registries/artifact_registry/graphql/utils/permissions';
import {
  buildRepositoryClientUrl,
  isContainerFormat,
} from 'ee/packages_and_registries/artifact_registry/utils';
import DeleteRepositoryModal from '../components/delete_repository_modal.vue';

export default {
  name: 'ArtifactRegistryRepositoryActions',
  components: {
    DeleteRepositoryModal,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlLoadingIcon,
  },
  mixins: [GlToastMixin, glFeatureFlagsMixin()],
  inject: {
    slug: { from: 'slug' },
    clientBaseUrl: { from: 'clientBaseUrl' },
    isRegistryReadOnly: { default: false },
  },
  props: {
    repository: {
      type: Object,
      required: true,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['manage-access'],
  data() {
    return {
      showDeleteModal: false,
      clearing: false,
    };
  },
  computed: {
    // The toggle renders as an icon, so its accessible name is all a screen reader
    // gets: it names the repository the actions belong to rather than saying only
    // "More actions".
    toggleText() {
      return sprintf(s__('ArtifactRegistry|More actions for %{name}'), {
        name: this.repository.name,
      });
    },
    clientUrl() {
      return buildRepositoryClientUrl({
        clientBaseUrl: this.clientBaseUrl,
        slug: this.slug,
        format: this.repository.format,
        name: this.repository.name,
      });
    },
    isRemote() {
      return this.repository.kind === REPOSITORY_KIND_REMOTE;
    },
    canDelete() {
      return (
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, REPOSITORY_PERMISSION_DELETE_REPOSITORY)
      );
    },
    canManageAccess() {
      return (
        Boolean(this.glFeatures.artifactRegistryRepositoryRoleManagementUi) &&
        permissionAllows(this.permissions, REPOSITORY_PERMISSION_READ_ROLE_ASSIGNMENT)
      );
    },
    canClearCache() {
      return (
        this.isRemote &&
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, REPOSITORY_PERMISSION_DELETE_ARTIFACT)
      );
    },
    hasItems() {
      return (
        Boolean(this.clientUrl) || this.canManageAccess || this.canClearCache || this.canDelete
      );
    },
    artifactConnectionQuery() {
      return isContainerFormat(this.repository.format)
        ? getRepositoryImagesQuery
        : getRepositoryPackagesQuery;
    },
    copyItem() {
      return {
        text: s__('ArtifactRegistry|Copy repository URL'),
        action: () => {
          this.closeDropdown();
          this.copyClientUrl();
        },
      };
    },
    manageAccessItem() {
      return {
        text: s__('ArtifactRegistry|Manage access'),
        action: () => {
          this.closeDropdown();
          this.$emit('manage-access');
        },
      };
    },
    clearCacheItem() {
      return {
        text: s__('ArtifactRegistry|Clear all cache'),
        variant: 'danger',
        action: () => this.clearCache(),
      };
    },
    deleteItem() {
      return {
        text: s__('ArtifactRegistry|Delete repository'),
        variant: 'danger',
        action: () => {
          this.closeDropdown();
          this.showDeleteModal = true;
        },
      };
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called from parent component via $refs
    focusToggle() {
      this.$refs.dropdown.focusToggle();
    },
    closeDropdown() {
      this.$refs.dropdown?.closeAndFocus();
    },
    // A menu item shows nothing once it is chosen, so the toast is what reports the
    // copy, and being a live region it is also what announces it. A failed write is
    // reported rather than swallowed: the user has no other signal that the clipboard
    // still holds what it held before.
    async copyClientUrl() {
      try {
        await copyToClipboard(this.clientUrl);
        this.$toast.show(s__('ArtifactRegistry|Repository URL copied to clipboard.'));
      } catch (error) {
        Sentry.captureException(error);
        this.$toast.show(s__('ArtifactRegistry|Failed to copy repository URL. Please try again.'));
      }
    },
    async clearCache() {
      if (this.clearing) return;

      this.clearing = true;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: clearRepositoryCacheMutation,
          variables: { input: { name: this.repository.name } },
          refetchQueries: [getRepositoryDetailQuery, this.artifactConnectionQuery],
        });

        const { errors } = data.clearRepositoryCache;

        if (errors.length) {
          createAlert({ message: errors.join(' ') });
          return;
        }

        this.$toast.show(s__('ArtifactRegistry|Cache successfully cleared.'));
      } catch (error) {
        createAlert({
          message: __('Something went wrong. Please try again.'),
          error,
          captureError: true,
        });
      } finally {
        this.clearing = false;
        this.closeDropdown();
      }
    },
  },
};
</script>

<template>
  <div>
    <gl-disclosure-dropdown
      v-if="hasItems"
      ref="dropdown"
      icon="ellipsis_v"
      :toggle-text="toggleText"
      text-sr-only
      category="tertiary"
      no-caret
      placement="bottom-end"
      :auto-close="false"
    >
      <!-- Left out rather than shown broken when the instance configures no Artifact
           Registry: there is no URL to hand over. -->
      <gl-disclosure-dropdown-item
        v-if="clientUrl"
        :item="copyItem"
        data-testid="copy-repository-url"
      />

      <gl-disclosure-dropdown-item
        v-if="canManageAccess"
        :item="manageAccessItem"
        data-testid="manage-access"
      />

      <gl-disclosure-dropdown-item
        v-if="canClearCache"
        :item="clearCacheItem"
        data-testid="clear-repository-cache"
      >
        <template #list-item>
          <gl-loading-icon v-if="clearing" class="gl-mr-2" inline />
          {{ clearCacheItem.text }}
        </template>
      </gl-disclosure-dropdown-item>

      <!-- The destructive action is marked out by its variant alone, with no divider
           above it: the design groups every item in one list. -->
      <gl-disclosure-dropdown-item
        v-if="canDelete"
        :item="deleteItem"
        data-testid="delete-repository"
      />
    </gl-disclosure-dropdown>

    <delete-repository-modal v-model="showDeleteModal" :repository="repository" />
  </div>
</template>
