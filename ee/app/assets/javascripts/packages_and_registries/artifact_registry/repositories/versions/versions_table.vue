<script>
import {
  GlBadge,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlLoadingIcon,
  GlTable,
  GlToastMixin,
  GlTooltipDirective,
} from '@gitlab/ui';
import { isEqual } from 'lodash-es';
import {
  REPOSITORY_FORMAT_RPM,
  REPOSITORY_PERMISSION_DELETE_ARTIFACT,
  VERSION_DETAIL_ROUTE_NAME,
} from 'ee/packages_and_registries/artifact_registry/constants';
import deleteVersionMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/delete_version.mutation.graphql';
import { executeDeleteMutation } from 'ee/packages_and_registries/artifact_registry/graphql/utils/delete_mutation';
import { permissionAllows } from 'ee/packages_and_registries/artifact_registry/graphql/utils/permissions';
import {
  formatHasFiles,
  humanSize,
  rpmBuildLabel,
  versionLabel,
  versionsTableFields,
} from 'ee/packages_and_registries/artifact_registry/utils';
import { s__, sprintf } from '~/locale';
import HelpIcon from '~/vue_shared/components/help_icon/help_icon.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import DeleteConfirmationModal from '../components/delete_confirmation_modal.vue';
import PullCommandDrawer from './pull_command_drawer.vue';
import SourceBlock from './source_block.vue';

export default {
  name: 'ArtifactRegistryVersionsTable',
  components: {
    DeleteConfirmationModal,
    GlBadge,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlLoadingIcon,
    GlTable,
    HelpIcon,
    PullCommandDrawer,
    SourceBlock,
    TimeAgoTooltip,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [GlToastMixin],
  inject: {
    isRegistryReadOnly: { default: false },
  },
  props: {
    versions: {
      type: Array,
      required: true,
    },
    format: {
      type: String,
      required: true,
    },
    artifact: {
      type: Object,
      required: true,
    },
    name: {
      type: String,
      required: true,
    },
    hiddenColumns: {
      type: Array,
      required: false,
      default: () => [],
    },
    sort: {
      type: Object,
      required: true,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['delete-accepted', 'sort-changed'],
  data() {
    return {
      activeVersion: null,
      versionToDelete: null,
      pendingDeletionIds: [],
      // Remounts the table: `GlTable` seeds its sort state in `data()` and never watches it.
      externalSortCount: 0,
      requestedSort: null,
    };
  },
  computed: {
    canDelete() {
      return (
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, REPOSITORY_PERMISSION_DELETE_ARTIFACT)
      );
    },
    fields() {
      return versionsTableFields(this.format).filter(
        ({ key }) => !this.hiddenColumns.includes(key),
      );
    },
    activeVersionName() {
      return this.activeVersion?.version ?? '';
    },
    activeVersionTags() {
      return this.activeVersion?.tags ?? [];
    },
    activeVersionEpoch() {
      return this.activeVersion?.epoch ?? null;
    },
    activeVersionRelease() {
      return this.activeVersion?.release ?? '';
    },
    activeVersionArchitecture() {
      return this.activeVersion?.architecture ?? '';
    },
    versionSortHint() {
      const { alphabeticalSort, rpmAlphabeticalSort } = this.$options.i18n;

      return this.format === REPOSITORY_FORMAT_RPM ? rpmAlphabeticalSort : alphabeticalSort;
    },
    deleteModalCopy() {
      const { deleteTitle, deleteBody, deleteBodyWithoutFiles, deleteVersionLabel } =
        this.$options.i18n;
      return {
        title: deleteTitle,
        body: formatHasFiles(this.format) ? deleteBody : deleteBodyWithoutFiles,
        name: this.versionToDelete ? this.buildName(this.versionToDelete) : '',
        actionText: deleteVersionLabel,
      };
    },
  },
  watch: {
    sort(sort) {
      if (isEqual(sort, this.requestedSort)) return;

      this.externalSortCount += 1;
    },
  },
  methods: {
    humanSize,
    versionLabel,
    versionRoute({ id: versionId }) {
      return {
        name: VERSION_DETAIL_ROUTE_NAME,
        params: { id: this.name, artifactId: this.artifact.id, versionId },
      };
    },
    requestSort({ sortBy, sortDesc }) {
      this.requestedSort = { sortBy, sortDesc };

      this.$emit('sort-changed', { sortBy, sortDesc });
    },
    buildName(version) {
      return this.format === REPOSITORY_FORMAT_RPM ? rpmBuildLabel(version) : version.version;
    },
    toggleText(version) {
      return sprintf(s__('ArtifactRegistry|More actions for %{name}'), { name: version });
    },
    pullCommandItem(version) {
      return {
        text: s__('ArtifactRegistry|View pull command'),
        action: () => {
          this.activeVersion = {
            version: version.version,
            tags: version.distTags,
            epoch: version.epoch,
            release: version.release,
            architecture: version.architecture,
          };
        },
      };
    },
    deleteItem(version) {
      return {
        text: this.$options.i18n.deleteVersionLabel,
        variant: 'danger',
        action: () => {
          this.versionToDelete = version;
        },
      };
    },
    isPendingDeletion({ id }) {
      return this.pendingDeletionIds.includes(id);
    },
    async deleteVersion({ id }) {
      if (this.pendingDeletionIds.includes(id)) return;

      const { path } = this.$route;
      this.pendingDeletionIds.push(id);

      try {
        const accepted = await executeDeleteMutation(this.$apollo, {
          mutation: deleteVersionMutation,
          input: { name: this.name, id },
        });

        if (!accepted) return;

        this.$toast.show(this.$options.i18n.deletionScheduled);
        if (path === this.$route.path) this.$emit('delete-accepted');
      } finally {
        this.pendingDeletionIds = this.pendingDeletionIds.filter((pendingId) => pendingId !== id);
      }
    },
  },
  i18n: {
    alphabeticalSort: s__(
      'ArtifactRegistry|Sorts alphabetically, not by version order. Ascending puts 1.10.0 before 1.9.0.',
    ),
    rpmAlphabeticalSort: s__(
      'ArtifactRegistry|Sorts alphabetically by version, ignoring epoch and release. Ascending puts 1.10.0 before 1.9.0.',
    ),
    deleteVersionLabel: s__('ArtifactRegistry|Delete version'),
    deleteTitle: s__('ArtifactRegistry|Delete version?'),
    deleteBody: s__(
      'ArtifactRegistry|This action permanently deletes version %{name} and all of its files. This action cannot be undone.',
    ),
    deleteBodyWithoutFiles: s__(
      'ArtifactRegistry|This action permanently deletes version %{name}. This action cannot be undone.',
    ),
    deletionScheduled: s__('ArtifactRegistry|Version successfully scheduled for deletion.'),
  },
};
</script>

<template>
  <div>
    <gl-table
      :key="externalSortCount"
      :busy="isLoading"
      :fields="fields"
      :items="versions"
      :sort-by="sort.sortBy"
      :sort-desc="sort.sortDesc"
      no-local-sorting
      stacked="md"
      @sort-changed="requestSort"
    >
      <template #table-busy>
        <!-- The guard keeps the spinner tied to the busy state: a stubbed table renders
             this slot whatever `busy` holds. -->
        <gl-loading-icon v-if="isLoading" size="sm" class="gl-my-5" />
      </template>

      <template #head(version)="{ label }">
        <span class="gl-inline-flex gl-items-center gl-gap-2">
          {{ label }}
          <help-icon
            v-gl-tooltip
            :title="versionSortHint"
            :aria-label="versionSortHint"
            data-testid="version-sort-hint"
          />
        </span>
      </template>

      <template #cell(version)="{ item }">
        <router-link
          :to="versionRoute(item)"
          :aria-label="buildName(item)"
          class="gl-font-semibold gl-text-default gl-wrap-anywhere"
          data-testid="version-name"
          >{{ versionLabel(item) }}</router-link
        >
      </template>

      <template #cell(release)="{ item }">
        <span data-testid="version-release">{{ item.release }}</span>
      </template>

      <template #cell(architecture)="{ item }">
        <span data-testid="version-architecture">{{ item.architecture }}</span>
      </template>

      <template #cell(tags)="{ item }">
        <div v-if="item.distTags.length" class="gl-flex gl-flex-wrap gl-gap-2">
          <gl-badge
            v-for="tag in item.distTags"
            :key="tag"
            variant="info"
            data-testid="version-tag"
            >{{ tag }}</gl-badge
          >
        </div>
        <span v-else class="gl-text-subtle" data-testid="version-untagged">{{
          s__('ArtifactRegistry|untagged')
        }}</span>
      </template>

      <template #cell(sizeBytes)="{ item }">
        <span v-if="item.sizeBytes != null" data-testid="version-size">{{
          humanSize(item.sizeBytes)
        }}</span>
      </template>

      <template #cell(createdAt)="{ item }">
        <time-ago-tooltip :time="item.createdAt" data-testid="version-published" />
      </template>

      <template #cell(source)="{ item }">
        <source-block :record="item" />
      </template>

      <template #cell(actions)="{ item }">
        <gl-disclosure-dropdown
          icon="ellipsis_v"
          :toggle-text="toggleText(buildName(item))"
          :loading="isPendingDeletion(item)"
          text-sr-only
          category="tertiary"
          no-caret
          placement="bottom-end"
          data-testid="version-actions"
        >
          <gl-disclosure-dropdown-item
            :item="pullCommandItem(item)"
            data-testid="view-pull-command"
          />
          <gl-disclosure-dropdown-item
            v-if="canDelete"
            :item="deleteItem(item)"
            data-testid="delete-version"
          />
        </gl-disclosure-dropdown>
      </template>
    </gl-table>

    <!-- One drawer for the table rather than one per row: the drawer it opens reads the
         row from `activeVersion`, and only one row's menu can be acted on at a time. -->
    <pull-command-drawer
      :open="Boolean(activeVersion)"
      :format="format"
      :artifact="artifact"
      :name="name"
      :version="activeVersionName"
      :tags="activeVersionTags"
      :epoch="activeVersionEpoch"
      :release="activeVersionRelease"
      :architecture="activeVersionArchitecture"
      @close="activeVersion = null"
    />

    <delete-confirmation-modal
      v-model="versionToDelete"
      v-bind="deleteModalCopy"
      @confirm="deleteVersion"
    />
  </div>
</template>
