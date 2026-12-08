<script>
import { getStorageValue } from '@gitlab/frontend-utils';
import { GlAlert, GlKeysetPagination, GlSkeletonLoader, GlToastMixin } from '@gitlab/ui';
import { isEqual, isNil, mapValues, omit, omitBy } from 'lodash-es';
import { fetchPolicies } from '~/lib/graphql';
import { s__, sprintf } from '~/locale';
import { getPageParams } from '~/packages_and_registries/shared/utils';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import NotFound from '../../components/not_found.vue';
import {
  ARTIFACT_SORT_DEFAULT,
  GRAPHQL_PAGE_SIZE,
  MANIFEST_SORT_COLUMNS,
  MANIFEST_SORT_VALUES,
  PAGE_NOT_FOUND_TITLE,
  REFERRERS_EXCLUDED_QUERY_VALUE,
  REFERRERS_QUERY_KEY,
  REPOSITORY_DETAIL_ROUTE_NAME,
  REPOSITORY_FORMAT_LABELS,
  REPOSITORY_FORMAT_LOGO_SIZE_HEADING,
  REPOSITORY_FORMAT_MAVEN,
  REPOSITORY_FORMAT_NPM,
  REPOSITORY_KIND_REMOTE,
  VERSION_LIST_COLUMNS_STORAGE_KEY,
  VERSION_LIST_OPTIONAL_COLUMNS,
  VERSION_SORT_COLUMNS,
  VERSION_SORT_VALUES,
} from '../../constants';
import getArtifactQuery from '../../graphql/queries/get_artifact.query.graphql';
import getArtifactManifestsQuery from '../../graphql/queries/get_artifact_manifests.query.graphql';
import getArtifactVersionsQuery from '../../graphql/queries/get_artifact_versions.query.graphql';
import getFilteredArtifactVersionsQuery from '../../graphql/queries/get_filtered_artifact_versions.query.graphql';
import { alertRefreshAfterDeleteFailed } from '../../graphql/utils/delete_mutation';
import {
  artifactDisplayName,
  artifactRemovedMessage,
  isContainerFormat,
  toFilterEnumValue,
  toFilterQueryValue,
  toSortEnumValue,
  toTableSort,
  versionListFamily,
} from '../../utils';
import FormatLogo from '../components/format_logo.vue';
import ArtifactActions from './artifact_actions.vue';
import { isEmptyRange, parseFilterQuery, toFilterQuery, toFilterVariables } from './list_filters';
import VersionListToolbar from './version_list_toolbar.vue';
import VersionsSection from './versions_section.vue';
import ViewOptions from './view_options.vue';

// A stored selection is filtered to the columns the family actually offers a switch for, so a
// column that has since gone, or a hand-edited entry, cannot hide one the popover cannot restore.
const storedHiddenColumns = (storageKey, family) => {
  const { value } = getStorageValue(storageKey);

  return Array.isArray(value)
    ? value.filter((column) => VERSION_LIST_OPTIONAL_COLUMNS[family].includes(column))
    : [];
};

const CURSOR_QUERY_KEYS = ['after', 'before'];

const NO_FILTERS = parseFilterQuery({});

// Artifact Registry ignores the filters on the Go, RPM, and Debian versions lists.
const FILTERED_VERSION_FORMATS = [REPOSITORY_FORMAT_MAVEN, REPOSITORY_FORMAT_NPM];

const filterKeyOf = (filters) => JSON.stringify(toFilterQuery(filters));

const EMPTY_CONNECTION = { nodes: [], pageInfo: {} };

const artifactConnectionOf = (repository, readsManifests) => {
  const artifact = readsManifests ? repository?.image : repository?.package;
  if (!artifact) return artifact;

  return readsManifests ? artifact.manifests : artifact.versions;
};

export default {
  name: 'ArtifactRegistryVersionList',
  components: {
    ArtifactActions,
    FormatLogo,
    GlAlert,
    GlKeysetPagination,
    GlSkeletonLoader,
    LocalStorageSync,
    NotFound,
    PageHeading,
    VersionListToolbar,
    VersionsSection,
    ViewOptions,
  },
  mixins: [GlToastMixin],
  inject: ['breadCrumbState', 'organizationGid'],
  data() {
    return {
      repository: undefined,
      hasError: false,
      artifactConnection: undefined,
      deleteReadPath: null,
      deleteFallbackPath: null,
      hasArtifactConnectionError: false,
      hiddenColumns: [],
      // Read variables per applied filter set, keyed by `filterKeyOf`, so returning to a set through
      // the route reuses the instants it was last applied with.
      filterInstants: {},
      loadedAt: Date.now(),
    };
  },
  apollo: {
    repository: {
      query: getArtifactQuery,
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      notifyOnNetworkStatusChange: true,
      variables() {
        return {
          organizationId: this.organizationGid,
          name: this.repositoryName,
          artifactId: this.artifactId,
        };
      },
      update: ({ organization }) => organization?.artifactRegistryRepository ?? null,
      result({ error }) {
        this.hasError = Boolean(error);
      },
      error() {
        this.hasError = true;
      },
    },
    artifactConnection: {
      // A server without the filter arguments refuses any document that names them, so only a
      // filtered read sends one.
      query() {
        if (this.readsManifests) return getArtifactManifestsQuery;

        return this.isFiltered ? getFilteredArtifactVersionsQuery : getArtifactVersionsQuery;
      },
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      // Each accepted delete needs a read started after that delete.
      context: { queryDeduplication: false },
      variables() {
        return {
          organizationId: this.organizationGid,
          name: this.repositoryName,
          artifactId: this.artifactId,
          sort: this.sortValue,
          // Only the manifests document declares it, so the versions read must not carry it.
          ...(this.readsManifests ? { includeReferrers: this.includeReferrers } : {}),
          ...this.filterVariables,
          first: GRAPHQL_PAGE_SIZE,
          // A backward page asks for `last` and carries `first: undefined`, so the page
          // params have to land after the default rather than beside it.
          ...this.pageParams,
        };
      },
      skip() {
        return !this.isPopulated || this.hasEmptyRange;
      },
      update({ organization }) {
        const repository = organization?.artifactRegistryRepository;
        return artifactConnectionOf(repository, this.readsManifests) ?? null;
      },
      result({ error, errors, loading, data }) {
        this.hasArtifactConnectionError = Boolean(error);
        if (loading || this.deleteFallbackPath !== this.$route.fullPath) return;

        const repository = data?.organization?.artifactRegistryRepository;
        if (
          !error &&
          !errors?.length &&
          artifactConnectionOf(repository, this.readsManifests) === null
        ) {
          this.redirectRemovedArtifact(this.format);
        }
        this.deleteFallbackPath = null;
      },
      error(error) {
        if (this.deleteFallbackPath === this.$route.fullPath) alertRefreshAfterDeleteFailed(error);
        this.deleteFallbackPath = null;
        this.hasArtifactConnectionError = true;
      },
    },
  },
  computed: {
    checkingDelete() {
      return (
        this.deleteReadPath === this.$route.path || this.deleteFallbackPath === this.$route.fullPath
      );
    },
    repositoryName() {
      return this.$route.params.id;
    },
    artifactId() {
      return this.$route.params.artifactId;
    },
    isLoading() {
      return this.$apollo.queries.repository.loading;
    },
    isInitialLoad() {
      return this.isLoading && this.repository === undefined;
    },
    deletePermissions() {
      if (this.isLoading || this.repository?.kind === REPOSITORY_KIND_REMOTE) return undefined;

      return this.repository?.userPermissions;
    },
    format() {
      return this.repository?.format;
    },
    artifact() {
      return this.repository?.image ?? this.repository?.package ?? null;
    },
    displayName() {
      return artifactDisplayName(this.artifact, this.format);
    },
    formatLabel() {
      return REPOSITORY_FORMAT_LABELS[this.format];
    },
    // A missing repository and a missing artifact render one outcome, so the view never
    // confirms that an artifact the viewer cannot see exists.
    isNotFound() {
      return !this.checkingDelete && !this.isInitialLoad && !this.hasError && !this.artifact;
    },
    isPopulated() {
      return Boolean(this.artifact);
    },
    readsManifests() {
      return isContainerFormat(this.format);
    },
    // The format arrives with the artifact read, so the key the selection lives under is not
    // knowable at init: it settles once the repository resolves.
    columnsStorageKey() {
      if (!this.format) return null;

      return `${VERSION_LIST_COLUMNS_STORAGE_KEY}-${versionListFamily(this.format)}`;
    },
    // An empty range skips the read, and a skipped query keeps the connection it last held.
    listedConnection() {
      return this.hasEmptyRange ? EMPTY_CONNECTION : this.artifactConnection;
    },
    rows() {
      return this.listedConnection?.nodes ?? [];
    },
    pageInfo() {
      return this.listedConnection?.pageInfo ?? {};
    },
    pageParams() {
      return getPageParams(this.$route.query, GRAPHQL_PAGE_SIZE);
    },
    // The format decides which columns sort, so a sort the route names is validated against
    // the set the active table offers rather than against both.
    sortColumns() {
      return this.readsManifests ? MANIFEST_SORT_COLUMNS : VERSION_SORT_COLUMNS;
    },
    sortValues() {
      return this.readsManifests ? MANIFEST_SORT_VALUES : VERSION_SORT_VALUES;
    },
    sortValue() {
      return toFilterEnumValue(this.$route.query.sort, this.sortValues) ?? ARTIFACT_SORT_DEFAULT;
    },
    sort() {
      return toTableSort(this.sortValue, this.sortColumns);
    },
    includeReferrers() {
      return this.$route.query[REFERRERS_QUERY_KEY] !== REFERRERS_EXCLUDED_QUERY_VALUE;
    },
    // A remote repository refuses a search, and a date filter under the Version sort. Only the
    // versions list takes filters here; `searchable` is for the manifests list, which takes no search.
    filtersOffered() {
      return (
        FILTERED_VERSION_FORMATS.includes(this.format) &&
        this.repository?.kind !== REPOSITORY_KIND_REMOTE
      );
    },
    searchable() {
      return !this.readsManifests;
    },
    filters() {
      if (!this.filtersOffered) return NO_FILTERS;

      return parseFilterQuery(this.$route.query, { searchable: this.searchable });
    },
    filterKey() {
      return filterKeyOf(this.filters);
    },
    isFiltered() {
      return Object.values(this.filters).some((value) => !isNil(value));
    },
    // A filter set reached only through the route resolves against the load time.
    filterVariables() {
      return this.filterInstants[this.filterKey] ?? toFilterVariables(this.filters, this.loadedAt);
    },
    hasEmptyRange() {
      return isEmptyRange(this.filters);
    },
    hasRowsError() {
      return (
        !this.checkingDelete &&
        this.isPopulated &&
        ((this.hasArtifactConnectionError && !this.hasEmptyRange) || this.listedConnection === null)
      );
    },
    isLoadingRows() {
      if (this.checkingDelete) return true;
      if (!this.isPopulated || this.hasRowsError) return false;

      return this.$apollo.queries.artifactConnection.loading || this.listedConnection === undefined;
    },
    emptyMessage() {
      const { emptyManifests, emptyVersions } = this.$options.i18n;

      return this.readsManifests ? emptyManifests : emptyVersions;
    },
    statusMessage() {
      if (this.checkingDelete) return this.$options.i18n.versionsLoading;
      if (this.hasError) return this.$options.i18n.unavailable;
      if (this.hasRowsError) {
        const { manifestsFailed, versionsFailed } = this.$options.i18n;

        return this.readsManifests ? manifestsFailed : versionsFailed;
      }
      if (this.isInitialLoad) return this.$options.i18n.loading;
      if (this.isNotFound) return this.$options.i18n.notFound;
      if (this.isLoadingRows) return this.$options.i18n.versionsLoading;
      if (!this.rows.length && this.isFiltered) {
        return sprintf(s__('ArtifactRegistry|No versions of %{name} match your filters.'), {
          name: this.displayName,
        });
      }
      if (!this.rows.length) return sprintf(this.emptyMessage, { name: this.displayName });

      return sprintf(this.$options.i18n.versionsLoaded, { name: this.displayName });
    },
  },
  watch: {
    '$route.fullPath': function clearUnrelatedFallback(path) {
      if (this.deleteFallbackPath !== path) this.deleteFallbackPath = null;
    },
    columnsStorageKey(storageKey) {
      this.hiddenColumns = storedHiddenColumns(storageKey, versionListFamily(this.format));
    },
    displayName: {
      immediate: true,
      handler(name) {
        this.breadCrumbState.updateArtifactName(name);
      },
    },
  },
  methods: {
    async onDeleteAccepted() {
      const route = this.$route;
      this.deleteReadPath = route.path;
      const { format, readsManifests } = this;
      // While a new page loads, the rendered cursor still belongs to the page we left.
      const { hasPreviousPage, startCursor } = this.$apollo.queries.artifactConnection.loading
        ? {}
        : this.pageInfo;
      let result;

      try {
        result = await this.$apollo.queries.artifactConnection.refetch();
      } catch (error) {
        alertRefreshAfterDeleteFailed(error);
        return;
      } finally {
        if (this.deleteReadPath === route.path) this.deleteReadPath = null;
      }

      if (this.$route.path !== route.path || result?.error || result?.errors?.length) return;

      const repository = result?.data?.organization?.artifactRegistryRepository;
      const list = artifactConnectionOf(repository, readsManifests);

      if (list === null) {
        this.redirectRemovedArtifact(format);
      } else if (this.$route === route && list?.nodes?.length === 0) {
        const query = this.pageQuery(hasPreviousPage ? { before: startCursor } : {});
        if (isEqual(query, route.query)) return;

        const resolved = this.$router.resolve({ path: route.path, query });
        this.deleteFallbackPath = (resolved.route ?? resolved).fullPath;
        this.pushQuery(query);
      }
    },
    async redirectRemovedArtifact(format) {
      this.deleteReadPath = this.$route.path;
      try {
        const result = await this.$router.push({
          name: REPOSITORY_DETAIL_ROUTE_NAME,
          params: { id: this.repositoryName },
        });
        // Router 4 resolves a failed navigation with an Error.
        if (!(result instanceof Error) && this.$route.name === REPOSITORY_DETAIL_ROUTE_NAME) {
          this.$toast.show(artifactRemovedMessage(format));
        }
      } catch {
        // Vue Router 3 rejects an aborted navigation.
      } finally {
        this.deleteReadPath = null;
      }
    },
    pushQuery(query) {
      if (isEqual(query, this.$route.query)) return;

      this.$router.push({ path: this.$route.path, query });
    },
    applyQueryParams(params) {
      const remainder = omit(this.$route.query, CURSOR_QUERY_KEYS);
      const applied = mapValues(params, toFilterQueryValue);
      const query = omitBy({ ...remainder, ...applied }, isNil);

      if (isEqual(query, remainder)) return;

      this.pushQuery(query);
    },
    applySort(sort) {
      this.applyQueryParams({ sort: toSortEnumValue(sort, this.sortColumns) });
    },
    // A newly applied set reads with the instants the toolbar measured. Re-applying the rendered set
    // keeps its instants, so the read after the route change is the only one.
    applyFilters({ query, variables }) {
      const key = filterKeyOf(parseFilterQuery(query, { searchable: this.searchable }));
      if (key !== this.filterKey) {
        this.filterInstants = { ...this.filterInstants, [key]: variables };
      }

      this.pushQuery(this.pageQuery(query));
    },
    clearFilters() {
      this.pushQuery(this.pageQuery(toFilterQuery()));
    },
    applyIncludeReferrers(includeReferrers) {
      this.applyQueryParams({
        [REFERRERS_QUERY_KEY]: includeReferrers ? null : REFERRERS_EXCLUDED_QUERY_VALUE,
      });
    },
    pageQuery(params) {
      const remainder = omit(this.$route.query, CURSOR_QUERY_KEYS);

      return omitBy({ ...remainder, ...params }, isNil);
    },
  },
  i18n: {
    unavailable: s__('ArtifactRegistry|The Artifact Central service is unavailable.'),
    loading: s__('ArtifactRegistry|Loading artifact details.'),
    versionsLoading: s__('ArtifactRegistry|Loading versions.'),
    versionsLoaded: s__('ArtifactRegistry|Version list for %{name} updated.'),
    versionsFailed: s__('ArtifactRegistry|Failed to load versions.'),
    manifestsFailed: s__('ArtifactRegistry|Failed to load manifests.'),
    emptyVersions: s__('ArtifactRegistry|No versions found for %{name}.'),
    emptyManifests: s__('ArtifactRegistry|No manifests found for %{name}.'),
    notFound: PAGE_NOT_FOUND_TITLE,
  },
  logoSize: REPOSITORY_FORMAT_LOGO_SIZE_HEADING,
};
</script>

<template>
  <div>
    <span
      class="gl-sr-only"
      aria-live="polite"
      aria-atomic="true"
      data-testid="versions-announcement"
      >{{ statusMessage }}</span
    >

    <gl-skeleton-loader v-if="isInitialLoad" :lines="2" :width="500" class="gl-mt-4" />

    <gl-alert v-else-if="hasError" variant="danger" :dismissible="false">
      {{ $options.i18n.unavailable }}
    </gl-alert>

    <not-found v-else-if="isNotFound" />

    <template v-else-if="isPopulated">
      <page-heading>
        <template #heading>
          <span class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
            <format-logo :format="format" :size="$options.logoSize" />
            <span class="gl-sr-only" data-testid="artifact-format-name">{{ formatLabel }}</span>
            <span class="gl-wrap-anywhere" data-testid="artifact-name">{{ displayName }}</span>
          </span>
        </template>

        <template #actions>
          <artifact-actions
            :artifact="artifact"
            :format="format"
            :name="repositoryName"
            :permissions="deletePermissions"
          />
        </template>
      </page-heading>

      <!-- Keyed on the storage key so each format family gets its own instance: one instance
           spanning a family change could write the arriving selection under the leaving key. -->
      <local-storage-sync
        :key="columnsStorageKey"
        :storage-key="columnsStorageKey"
        :value="hiddenColumns"
      />

      <div
        class="gl-mb-3 gl-flex gl-flex-col gl-gap-3 @md/panel:gl-flex-row @md/panel:gl-items-start"
        :class="{ 'gl-bg-subtle gl-p-5': filtersOffered }"
      >
        <version-list-toolbar
          v-if="filtersOffered"
          class="gl-min-w-0 gl-grow"
          :filters="filters"
          :searchable="searchable"
          @apply-filters="applyFilters"
        />

        <view-options
          class="gl-ml-auto"
          :format="format"
          :hidden-columns="hiddenColumns"
          :include-referrers="includeReferrers"
          @input="hiddenColumns = $event"
          @referrers-changed="applyIncludeReferrers"
        />
      </div>

      <versions-section
        :format="format"
        :artifact="artifact"
        :name="repositoryName"
        :rows="rows"
        :loading="isLoadingRows"
        :has-error="hasRowsError"
        :filtered="isFiltered"
        :hidden-columns="hiddenColumns"
        :sort="sort"
        :permissions="deletePermissions"
        @clear-filters="clearFilters"
        @delete-accepted="onDeleteAccepted"
        @sort-changed="applySort"
      />

      <div class="gl-mt-3 gl-flex gl-justify-center">
        <gl-keyset-pagination
          v-bind="pageInfo"
          :disabled="isLoadingRows"
          @prev="pushQuery(pageQuery({ before: $event }))"
          @next="pushQuery(pageQuery({ after: $event }))"
        />
      </div>
    </template>
  </div>
</template>
