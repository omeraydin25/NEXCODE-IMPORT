<script>
import {
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlLoadingIcon,
  GlToastMixin,
} from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { REPOSITORY_EDIT_ROUTE_NAME } from 'ee/packages_and_registries/artifact_registry/constants';
import clearRepositoryCacheMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/clear_repository_cache.mutation.graphql';
import dissociateUpstreamRepositoryMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/dissociate_upstream_repository.mutation.graphql';
import {
  evictClearedRepositoryDetails,
  evictDissociatedUpstreamRepositories,
} from 'ee/packages_and_registries/artifact_registry/graphql/utils/cache_update';
import { executeDeleteMutation } from 'ee/packages_and_registries/artifact_registry/graphql/utils/delete_mutation';
import {
  upstreamActions,
  upstreamHasActions,
} from 'ee/packages_and_registries/artifact_registry/graphql/utils/permissions';

export default {
  name: 'ArtifactRegistryUpstreamRepositoryActions',
  components: {
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlLoadingIcon,
  },
  mixins: [GlToastMixin],
  inject: {
    isRegistryReadOnly: { default: false },
  },
  props: {
    upstreamRepository: {
      type: Object,
      required: true,
    },
    associationId: {
      type: String,
      required: true,
    },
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
  data() {
    return {
      clearing: false,
      removing: false,
    };
  },
  computed: {
    toggleText() {
      return sprintf(s__('ArtifactRegistry|More actions for %{name}'), {
        name: this.upstreamRepository.name,
      });
    },
    allowed() {
      return upstreamActions(this.upstreamRepository, this.permissions);
    },
    hasItems() {
      return (
        !this.isRegistryReadOnly && upstreamHasActions(this.upstreamRepository, this.permissions)
      );
    },
    editItem() {
      return {
        text: s__('ArtifactRegistry|Edit repository'),
        to: { name: REPOSITORY_EDIT_ROUTE_NAME, params: { id: this.upstreamRepository.name } },
      };
    },
    clearCacheItem() {
      return {
        text: s__('ArtifactRegistry|Clear all cache'),
        variant: 'danger',
        action: () => this.clearCache(),
      };
    },
    removeItem() {
      return {
        text: s__('ArtifactRegistry|Remove repository'),
        variant: 'danger',
        action: () => this.remove(),
        extraAttrs: {
          'aria-label': sprintf(s__('ArtifactRegistry|Remove repository %{name}'), {
            name: this.upstreamRepository.name,
          }),
        },
      };
    },
  },
  methods: {
    closeDropdown() {
      this.$refs.dropdown?.closeAndFocus();
    },
    async clearCache() {
      if (this.clearing) return;

      this.clearing = true;
      const { name } = this.upstreamRepository;

      try {
        const accepted = await executeDeleteMutation(this.$apollo, {
          mutation: clearRepositoryCacheMutation,
          input: { name },
          update: evictClearedRepositoryDetails(name),
        });

        if (!accepted) return;

        this.$toast.show(
          sprintf(s__('ArtifactRegistry|Cache clear successfully scheduled for %{name}.'), {
            name,
          }),
        );
      } finally {
        this.clearing = false;
        this.closeDropdown();
      }
    },
    async remove() {
      if (this.removing) return;

      this.removing = true;
      this.closeDropdown();
      const { name, format } = this.repository;

      try {
        const accepted = await executeDeleteMutation(this.$apollo, {
          mutation: dissociateUpstreamRepositoryMutation,
          input: { name, format, associationId: this.associationId },
          update: evictDissociatedUpstreamRepositories(name),
        });

        if (!accepted) return;

        this.$toast.show(
          sprintf(s__('ArtifactRegistry|%{name} removed from this virtual repository.'), {
            name: this.upstreamRepository.name,
          }),
        );
      } finally {
        this.removing = false;
      }
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown
    v-if="hasItems"
    ref="dropdown"
    icon="ellipsis_v"
    :toggle-text="toggleText"
    :loading="removing"
    :auto-close="false"
    text-sr-only
    category="tertiary"
    no-caret
    placement="bottom-end"
    data-testid="upstream-actions"
  >
    <gl-disclosure-dropdown-item
      v-if="allowed.edit"
      :item="editItem"
      data-testid="edit-upstream-repository"
      @action="closeDropdown"
    />

    <gl-disclosure-dropdown-item
      v-if="allowed.clearCache"
      :item="clearCacheItem"
      data-testid="clear-upstream-cache"
    >
      <template #list-item>
        <gl-loading-icon v-if="clearing" class="gl-mr-2" inline />
        {{ clearCacheItem.text }}
      </template>
    </gl-disclosure-dropdown-item>

    <gl-disclosure-dropdown-item
      v-if="allowed.remove"
      :item="removeItem"
      data-testid="remove-upstream-repository"
    />
  </gl-disclosure-dropdown>
</template>
