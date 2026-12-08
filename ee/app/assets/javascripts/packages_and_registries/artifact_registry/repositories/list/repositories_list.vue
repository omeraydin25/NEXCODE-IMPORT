<script>
import { getStorageValue, removeStorageValue } from '@gitlab/frontend-utils';
import emptyStateSvgPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-package-md.svg';
import { GlAlert, GlButton, GlEmptyState, GlKeysetPagination, GlSkeletonLoader } from '@gitlab/ui';
import { isEqual, isNil, mapValues, omit, omitBy } from 'lodash-es';
import { fetchPolicies } from '~/lib/graphql';
import { s__ } from '~/locale';
import { getPageParams } from '~/packages_and_registries/shared/utils';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import NotFound from '../../components/not_found.vue';
import CreateButton from '../components/create_button.vue';
import {
  GRAPHQL_PAGE_SIZE,
  NAMESPACE_PERMISSION_CREATE_REPOSITORY,
  PAGE_NOT_FOUND_TITLE,
  REPOSITORIES_OPTIONAL_COLUMNS,
  REPOSITORIES_SORT_STORAGE_KEY,
  REPOSITORY_KIND_VALUES,
  REPOSITORY_SORT_COLUMNS,
  REPOSITORY_SORT_DEFAULT,
  REPOSITORY_SORT_VALUES,
} from '../../constants';
import { availableRepositoryFormats } from '../../formats';
import { toFilterEnumValue, toFilterQueryValue, toSortEnumValue, toTableSort } from '../../utils';
import { permissionAllows } from '../../graphql/utils/permissions';
import getNamespaceStatisticsQuery from '../../graphql/queries/get_namespace_statistics.query.graphql';
import getRegistryPermissionsQuery from '../../graphql/queries/get_registry_permissions.query.graphql';
import getRepositoriesQuery from '../../graphql/queries/get_repositories.query.graphql';
import SigningKeysPanel from '../signing_keys/signing_keys_panel.vue';
import RepositoriesHeader from './repositories_header.vue';
import RepositoriesTable from './repositories_table.vue';
import RepositoriesToolbar from './repositories_toolbar.vue';

// `getPageParams` reads the two cursors back out of the route query under these keys.
const CURSOR_QUERY_KEYS = ['after', 'before'];

const COLUMNS_STORAGE_KEY = 'artifact-registry-repositories-columns';

// One read, so the evict decision and the sort the page renders cannot disagree.
// `LocalStorageSync` writes on a change alone, so a value this page cannot read is never
// replaced by the default it renders instead: it would sit there until the reader sorts by hand.
const readStoredSort = () => {
  const { exists, value } = getStorageValue(REPOSITORIES_SORT_STORAGE_KEY);
  const sort = REPOSITORY_SORT_VALUES.includes(value) ? value : null;

  if (exists && !sort) removeStorageValue(REPOSITORIES_SORT_STORAGE_KEY);

  return sort;
};

const readStoredHiddenColumns = () => {
  const { value } = getStorageValue(COLUMNS_STORAGE_KEY);

  return Array.isArray(value)
    ? value.filter((column) => REPOSITORIES_OPTIONAL_COLUMNS.includes(column))
    : [];
};

export default {
  name: 'ArtifactRegistryRepositoriesList',
  components: {
    CreateButton,
    GlAlert,
    GlButton,
    GlEmptyState,
    GlKeysetPagination,
    GlSkeletonLoader,
    LocalStorageSync,
    NotFound,
    RepositoriesHeader,
    RepositoriesTable,
    RepositoriesToolbar,
    SigningKeysPanel,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: ['organizationGid'],
  data() {
    return {
      repositoriesConnection: undefined,
      statistics: null,
      registryPermissions: undefined,
      hasError: false,
      // Read here rather than in a hook: the smart query below is created before any of
      // them and reads `sortValue`, so a stored sort arriving later sends the default
      // first and has that request cancelled.
      storedSort: readStoredSort(),
      hiddenColumns: readStoredHiddenColumns(),
      signingKeysOpen: false,
    };
  },
  apollo: {
    repositoriesConnection: {
      query: getRepositoriesQuery,
      // The cache keys the connection on its filters and sort, so every page of one
      // selection shares an entry and a cache-first read would answer a page change
      // with the page already held.
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      variables() {
        return {
          organizationId: this.organizationGid,
          ...this.filters,
          sort: this.sortValue,
          first: GRAPHQL_PAGE_SIZE,
          // A backward page asks for `last` and carries `first: undefined`, so the page
          // params have to land after the default rather than beside it.
          ...this.pageParams,
        };
      },
      update: ({ organization }) => organization?.artifactRegistryRepositories ?? null,
      error() {
        this.hasError = true;
      },
    },
    // Its variables never change, so a filter, sort, or page change does not re-read it; a mount
    // does, so figures changed on another route are fresh on return.
    statistics: {
      query: getNamespaceStatisticsQuery,
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      variables() {
        return { organizationId: this.organizationGid };
      },
      update: ({ organization }) => organization?.artifactRegistry?.statistics ?? null,
      error() {
        this.statistics = null;
      },
      // A failed re-read still carries the previous figures, which `update` re-applies after
      // `error` ran; this runs last, so the clear sticks.
      result({ error }) {
        if (error) this.statistics = null;
      },
    },
    registryPermissions: {
      query: getRegistryPermissionsQuery,
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      variables() {
        return { organizationId: this.organizationGid };
      },
      update: ({ organization }) => organization?.artifactRegistry?.userPermissions ?? null,
      error() {
        this.registryPermissions = null;
      },
      result({ error }) {
        if (error) this.registryPermissions = null;
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.repositoriesConnection.loading;
    },
    isInitialLoad() {
      return this.isLoading && this.repositoriesConnection === undefined;
    },
    hasResult() {
      return !this.isLoading && !this.hasError;
    },
    isUnavailable() {
      return !this.isLoading && this.hasError;
    },
    // The connection resolves null for a namespace the viewer cannot see, so the view
    // renders the not-found state alone rather than confirming the namespace exists.
    isNotFound() {
      return this.hasResult && this.repositoriesConnection === null;
    },
    repositories() {
      return this.repositoriesConnection?.nodes ?? [];
    },
    pageInfo() {
      return this.repositoriesConnection?.pageInfo ?? {};
    },
    permissions() {
      return this.$apollo.queries.registryPermissions.loading
        ? undefined
        : this.registryPermissions;
    },
    pageParams() {
      return getPageParams(this.$route.query, GRAPHQL_PAGE_SIZE);
    },
    filters() {
      const { format, kind } = this.$route.query;

      return {
        format: toFilterEnumValue(
          format,
          availableRepositoryFormats({ glFeatures: this.glFeatures }),
        ),
        kind: toFilterEnumValue(kind, REPOSITORY_KIND_VALUES),
      };
    },
    // The query wins over the stored preference, so a shared link renders the sort it
    // names whatever the recipient has stored.
    sortValue() {
      return (
        toFilterEnumValue(this.$route.query.sort, REPOSITORY_SORT_VALUES) ??
        this.storedSort ??
        REPOSITORY_SORT_DEFAULT
      );
    },
    sort() {
      return toTableSort(this.sortValue, REPOSITORY_SORT_COLUMNS);
    },
    hasFilters() {
      return Object.values(this.filters).some((value) => value !== null);
    },
    hasNoRepositories() {
      return this.hasResult && !this.isNotFound && this.repositories.length === 0;
    },
    isEmpty() {
      return this.hasNoRepositories && !this.hasFilters;
    },
    isAwaitingEmptyVerdict() {
      return this.isEmpty && this.permissions === undefined;
    },
    // The API leaves out repositories the viewer cannot read, so an empty list cannot tell
    // "no role" from "no repositories". A viewer who can create holds a role, so only one who
    // cannot gets the hint, and the hint claims neither.
    isEmptyWithoutCreate() {
      return (
        this.isEmpty && !permissionAllows(this.permissions, NAMESPACE_PERMISSION_CREATE_REPOSITORY)
      );
    },
    emptyTitle() {
      return this.isEmptyWithoutCreate
        ? s__('ArtifactRegistry|No repositories found')
        : s__('ArtifactRegistry|No repositories yet');
    },
    emptyDescription() {
      return this.isEmptyWithoutCreate
        ? s__(
            'ArtifactRegistry|The registry either has no repositories, or you cannot view them. If you need access, contact an Artifact Admin.',
          )
        : s__(
            'ArtifactRegistry|Use repositories to store and distribute artifacts for your organization.',
          );
    },
    isZeroResult() {
      return this.hasNoRepositories && this.hasFilters;
    },
    resultMessage() {
      if (this.isLoading || this.isAwaitingEmptyVerdict)
        return s__('ArtifactRegistry|Loading repositories.');
      if (this.isUnavailable) return this.$options.i18n.unavailable;
      if (this.isNotFound) return this.$options.i18n.notFound;
      // The live region reads the filtered miss in the view's own terms: "No results
      // found" alone does not say what was searched.
      if (this.isZeroResult) return s__('ArtifactRegistry|No repositories match your filters.');
      if (this.isEmptyWithoutCreate) return s__('ArtifactRegistry|No repositories found.');
      if (this.isEmpty) return s__('ArtifactRegistry|This organization has no repositories yet.');

      return s__('ArtifactRegistry|Repositories list updated.');
    },
  },
  created() {
    this.restoreStoredSort();
  },
  methods: {
    // vue-router rejects a push to the route it already holds, so a navigation that
    // would leave the query as it is does not happen at all.
    pushQuery(query) {
      if (isEqual(query, this.$route.query)) return;

      this.$router.push({ path: this.$route.path, query });
    },
    // The cursor is an opaque keyset over the active page, so it cannot carry across a
    // change to what is being paged. Dropping it whenever the rest of the query changes
    // resets to the first page without enumerating which keys the page writes.
    // Named for the route query rather than the filters, because the sort travels it too.
    applyQueryParams(params) {
      const remainder = omit(this.$route.query, CURSOR_QUERY_KEYS);
      const applied = mapValues(params, toFilterQueryValue);
      const query = omitBy({ ...remainder, ...applied }, isNil);

      // An unchanged selection keeps the active cursor, which `remainder` has dropped.
      if (isEqual(query, remainder)) return;

      this.pushQuery(query);
    },
    applyFilters(filters) {
      this.applyQueryParams(filters);
    },
    applySort(sort) {
      this.applyQueryParams({ sort: toSortEnumValue(sort, REPOSITORY_SORT_COLUMNS) });
    },
    openSigningKeys() {
      if (this.signingKeysOpen) {
        this.$refs.signingKeysPanel.focus();
      } else {
        this.signingKeysOpen = true;
      }
    },
    closeSigningKeys() {
      this.signingKeysOpen = false;
      this.$refs.header.focusToggle();
    },
    clearFilters() {
      this.applyFilters({ format: null, kind: null });
    },
    // A page is reached forward or backward, never both, so writing one cursor drops
    // the other. Holding it in the route query is what makes a page shareable and
    // survive a reload.
    goToPage(cursor) {
      const remainder = omit(this.$route.query, CURSOR_QUERY_KEYS);

      this.pushQuery(omitBy({ ...remainder, ...cursor }, isNil));
    },
    nextPage(endCursor) {
      this.goToPage({ after: endCursor });
    },
    previousPage(startCursor) {
      this.goToPage({ before: startCursor });
    },
    // `sortValue` already renders the stored sort; this only brings the URL into line so
    // the order is shareable. An absent `sort` already renders the default.
    restoreStoredSort() {
      if (this.$route.query.sort) return;
      if (!this.storedSort || this.storedSort === REPOSITORY_SORT_DEFAULT) return;

      // The cursor was cut against a different order. Replacing keeps arrival off the
      // back stack.
      const remainder = omit(this.$route.query, CURSOR_QUERY_KEYS);

      this.$router.replace({
        path: this.$route.path,
        query: { ...remainder, sort: toFilterQueryValue(this.storedSort) },
      });
    },
  },
  sortStorageKey: REPOSITORIES_SORT_STORAGE_KEY,
  columnsStorageKey: COLUMNS_STORAGE_KEY,
  emptyStateSvgPath,
  i18n: {
    unavailable: s__('ArtifactRegistry|The Artifact Central service is unavailable.'),
    notFound: PAGE_NOT_FOUND_TITLE,
  },
};
</script>

<template>
  <div>
    <span
      class="gl-sr-only"
      aria-live="polite"
      aria-atomic="true"
      data-testid="result-announcement"
      >{{ resultMessage }}</span
    >

    <!-- Write-only, with no listener for the restore this emits on mount: the page has
         already read the stored sort itself by then. -->
    <local-storage-sync :storage-key="$options.sortStorageKey" :value="sortValue" />
    <local-storage-sync :storage-key="$options.columnsStorageKey" :value="hiddenColumns" />

    <gl-skeleton-loader
      v-if="isInitialLoad || isAwaitingEmptyVerdict"
      :lines="2"
      :width="500"
      class="gl-mt-4"
    />

    <not-found v-else-if="isNotFound" />

    <gl-empty-state
      v-else-if="isEmpty"
      :svg-path="$options.emptyStateSvgPath"
      :title="emptyTitle"
      :description="emptyDescription"
      :header-level="1"
    >
      <template #actions>
        <create-button :permissions="permissions" />
      </template>
    </gl-empty-state>

    <template v-else>
      <repositories-header
        ref="header"
        :permissions="permissions"
        :statistics="statistics"
        @open-signing-keys="openSigningKeys"
      />
      <signing-keys-panel
        ref="signingKeysPanel"
        :open="signingKeysOpen"
        :permissions="permissions"
        @close="closeSigningKeys"
      />

      <gl-alert v-if="isUnavailable" variant="danger" :dismissible="false">
        {{ $options.i18n.unavailable }}
      </gl-alert>

      <template v-else>
        <repositories-toolbar
          :filters="filters"
          :hidden-columns="hiddenColumns"
          @apply-filter="applyFilters"
          @hidden-columns-changed="hiddenColumns = $event"
        />

        <gl-empty-state
          v-if="isZeroResult"
          :svg-path="$options.emptyStateSvgPath"
          :title="__('No results found')"
          :description="
            s__('ArtifactRegistry|Edit or clear your filters to see more repositories.')
          "
        >
          <template #actions>
            <gl-button data-testid="clear-filters" @click="clearFilters">
              {{ __('Clear filters') }}
            </gl-button>
          </template>
        </gl-empty-state>

        <template v-else>
          <repositories-table
            :repositories="repositories"
            :sort="sort"
            :hidden-columns="hiddenColumns"
            :is-loading="isLoading"
            @sort-changed="applySort"
          />

          <div class="gl-mt-3 gl-flex gl-justify-center">
            <gl-keyset-pagination v-bind="pageInfo" @prev="previousPage" @next="nextPage" />
          </div>
        </template>
      </template>
    </template>
  </div>
</template>
