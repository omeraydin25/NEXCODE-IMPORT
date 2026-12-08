<script>
import { GlDisclosureDropdown, GlDisclosureDropdownItem, GlIcon } from '@gitlab/ui';
import { n__, s__, sprintf } from '~/locale';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  NAMESPACE_PERMISSION_READ_REPOSITORY,
  NAMESPACE_PERMISSION_READ_ROLE_ASSIGNMENT,
} from '../../constants';
import { permissionAllows } from '../../graphql/utils/permissions';
import CreateButton from '../components/create_button.vue';
import { formattedCount, humanSizeClamped, toCount } from '../../utils';

export default {
  name: 'ArtifactRegistryRepositoriesHeader',
  components: {
    CreateButton,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlIcon,
    PageHeading,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: {
    organizationAccessPath: { default: null },
  },
  props: {
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
    statistics: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['open-signing-keys'],
  computed: {
    canManageAccess() {
      return (
        Boolean(this.organizationAccessPath) &&
        permissionAllows(this.permissions, NAMESPACE_PERMISSION_READ_ROLE_ASSIGNMENT)
      );
    },
    manageAccessItem() {
      return {
        text: s__('ArtifactRegistry|Manage access'),
        href: this.organizationAccessPath,
      };
    },
    canSeeSigningKeys() {
      return (
        Boolean(this.glFeatures.artifactRegistryRpmUi) &&
        permissionAllows(this.permissions, NAMESPACE_PERMISSION_READ_REPOSITORY)
      );
    },
    signingKeysItem() {
      return {
        text: s__('ArtifactRegistry|Signing keys'),
        action: () => {
          this.$refs.dropdown.closeAndFocus();
          this.$emit('open-signing-keys');
        },
      };
    },
    // Each figure is nullable on its own. An unknown one is left out rather than rendered as
    // zero, which would read as an empty namespace.
    statisticsItems() {
      const { repositoriesCount, deduplicatedSizeBytes } = this.statistics ?? {};
      const items = [];

      if (repositoriesCount != null) {
        items.push({
          testId: 'repositories-count',
          icon: 'infrastructure-registry',
          text: sprintf(
            n__(
              'ArtifactRegistry|%{count} repository',
              'ArtifactRegistry|%{count} repositories',
              toCount(repositoriesCount),
            ),
            { count: formattedCount(repositoriesCount) },
          ),
        });
      }

      if (deduplicatedSizeBytes != null) {
        items.push({
          testId: 'storage-used',
          icon: 'archive',
          label: s__('ArtifactRegistry|Storage used'),
          text: humanSizeClamped(deduplicatedSizeBytes),
        });
      }

      return items;
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called from parent component via $refs
    focusToggle() {
      this.$refs.dropdown?.focusToggle();
    },
  },
};
</script>

<template>
  <page-heading :heading="s__('ArtifactRegistry|Repositories')">
    <template v-if="statisticsItems.length" #description>
      <div class="gl-flex gl-flex-wrap gl-gap-5" data-testid="statistics-summary">
        <span
          v-for="item in statisticsItems"
          :key="item.testId"
          class="gl-flex gl-items-center gl-gap-2 gl-text-default"
          :data-testid="item.testId"
        >
          <gl-icon :name="item.icon" />
          <span v-if="item.label" class="gl-sr-only">{{ item.label }}</span>
          {{ item.text }}
        </span>
      </div>
    </template>
    <template #actions>
      <create-button :permissions="permissions" placement="bottom-end" />
      <gl-disclosure-dropdown
        v-if="canManageAccess || canSeeSigningKeys"
        ref="dropdown"
        icon="ellipsis_v"
        :toggle-text="__('More actions')"
        text-sr-only
        category="tertiary"
        no-caret
        placement="bottom-end"
        data-testid="header-actions"
      >
        <gl-disclosure-dropdown-item
          v-if="canManageAccess"
          :item="manageAccessItem"
          data-testid="manage-access"
        />
        <gl-disclosure-dropdown-item
          v-if="canSeeSigningKeys"
          :item="signingKeysItem"
          data-testid="signing-keys"
        />
      </gl-disclosure-dropdown>
    </template>
  </page-heading>
</template>
