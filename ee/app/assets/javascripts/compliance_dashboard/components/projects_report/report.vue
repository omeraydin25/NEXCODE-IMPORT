<script>
import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { fetchPolicies } from '~/lib/graphql';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPENAME_PROJECT } from '~/graphql_shared/constants';

import {
  GRAPHQL_PAGE_SIZE,
  FRAMEWORKS_FILTER_VALUE_NO_FRAMEWORK,
  DEFAULT_PROJECT_STATUS,
  PROJECT_STATUS_ALL,
  PROJECT_STATUS_ARCHIVED,
  PROJECT_STATUS_NON_ARCHIVED,
} from 'ee/compliance_dashboard/constants';
import {
  mapFiltersToUrlParams,
  mapQueryToFilters,
  checkFilterForChange,
  withDefaultProjectStatus,
} from 'ee/compliance_dashboard/utils';
import complianceFrameworksGroupProjects from '../../graphql/compliance_frameworks_group_projects.query.graphql';
import { mapProjects } from '../../graphql/mappers';
import Pagination from '../shared/pagination.vue';
import Filters from '../shared/filters.vue';
import ProjectsTable from './projects_table.vue';

export default {
  name: 'ComplianceFrameworkProjectsReport',
  components: {
    Filters,
    GlAlert,
    GlLink,
    GlSprintf,
    Pagination,
    ProjectsTable,
  },
  props: {
    groupPath: {
      type: String,
      required: true,
    },
    groupName: {
      type: String,
      required: true,
    },
    groupComplianceCenterPath: {
      type: String,
      required: false,
      default: null,
    },
    projectId: {
      type: String,
      required: false,
      default: null,
    },
    projectPath: {
      type: String,
      required: false,
      default: null,
    },
    projectName: {
      type: String,
      required: false,
      default: null,
    },
    rootAncestor: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      hasQueryError: false,
      projects: {
        list: [],
        pageInfo: {},
      },
      shouldShowUpdatePopover: false,
    };
  },
  apollo: {
    projects: {
      query: complianceFrameworksGroupProjects,
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
      // See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/118580#note_1366339919 for explanation
      // why we need nextFetchPolicy
      nextFetchPolicy: fetchPolicies.CACHE_FIRST,
      variables() {
        const baseVariables = {
          groupPath: this.groupPath,
          ...this.paginationCursors,
          ...this.filterParams,
        };

        if (this.projectId) {
          baseVariables.ids = [convertToGraphQLId(TYPENAME_PROJECT, this.projectId)];
        }

        return baseVariables;
      },
      update(data) {
        const { nodes, pageInfo } = data?.group?.projects || {};

        return {
          list: mapProjects(nodes),
          pageInfo,
        };
      },
      error(e) {
        Sentry.captureException(e);
        this.hasQueryError = true;
      },
    },
  },
  computed: {
    isLoading() {
      return Boolean(this.$apollo.queries.projects.loading);
    },
    showPagination() {
      const { hasPreviousPage, hasNextPage } = this.projects.pageInfo || {};
      return hasPreviousPage || hasNextPage;
    },
    paginationCursors() {
      const { before, after } = this.$route.query;

      if (before) {
        return {
          before,
          last: this.perPage,
        };
      }

      return {
        after,
        first: this.perPage,
      };
    },
    filterParams() {
      const { project, group, ...queryParams } = this.$route.query;
      const filters = { frameworks: [], frameworksNot: [] };
      const frameworks = queryParams['framework[]'];
      const notFrameworks = queryParams['not[framework][]'];
      const { projectStatus } = this;

      const getFrameworkParams = (params, presenceType) => {
        const frameworksArray = Array.isArray(params) ? params : [params];
        const filteredFrameworks = frameworksArray.filter((f) => {
          if (f === FRAMEWORKS_FILTER_VALUE_NO_FRAMEWORK.id) {
            filters.presenceFilter = presenceType;
            return false;
          }
          return true;
        });
        return filteredFrameworks;
      };

      if (frameworks) {
        filters.frameworks = getFrameworkParams(frameworks, 'NONE');
      }

      if (notFrameworks) {
        filters.frameworksNot = getFrameworkParams(notFrameworks, 'ANY');
      }

      if (project) {
        filters.project = project;
      }

      if (group) {
        filters.groupPath = group;
      }

      if (projectStatus === PROJECT_STATUS_ARCHIVED) {
        filters.archivedOnly = true;
      } else if (projectStatus === PROJECT_STATUS_NON_ARCHIVED) {
        filters.includeArchived = false;
        filters.notAimedForDeletion = true;
      }
      // PROJECT_STATUS_ALL (a cleared token) adds nothing: the API includes
      // archived and pending-deletion projects unless told otherwise.

      return filters;
    },
    projectStatus() {
      // The project-level view has no filter bar, so it must not hide the
      // project it is scoped to just because that project is archived.
      if (this.projectId) {
        return PROJECT_STATUS_ALL;
      }

      return this.$route.query.project_status ?? DEFAULT_PROJECT_STATUS;
    },
    explicitFilters() {
      return mapQueryToFilters(this.$route.query);
    },
    filters() {
      if (this.$route.query.project_status !== undefined) {
        return this.explicitFilters;
      }

      return withDefaultProjectStatus(this.explicitFilters);
    },
    perPage() {
      return parseInt(this.$route.query.perPage || GRAPHQL_PAGE_SIZE, 10);
    },
    hasFilters() {
      return this.filters.length !== 0;
    },
  },
  methods: {
    loadPrevPage(previousCursor) {
      this.$router.push({
        query: {
          ...this.$route.query,
          before: previousCursor,
          after: undefined,
        },
      });
    },
    loadNextPage(nextCursor) {
      this.$router.push({
        query: {
          ...this.$route.query,
          before: undefined,
          after: nextCursor,
        },
      });
    },
    onPageSizeChange(perPage) {
      this.$router.push({
        query: {
          ...this.$route.query,
          before: undefined,
          after: undefined,
          perPage,
        },
      });
    },
    onFiltersChanged(filters) {
      this.shouldShowUpdatePopover = false;
      const newFilters = mapFiltersToUrlParams(filters);
      if (checkFilterForChange({ currentFilters: this.$route.query, newFilters })) {
        this.$router.push({
          query: {
            before: undefined,
            after: undefined,
            ...newFilters,
          },
        });
      } else {
        this.$apollo.queries.projects.refetch();
      }
    },
    showUpdatePopoverIfNeeded() {
      if (this.explicitFilters.length) {
        this.shouldShowUpdatePopover = true;
      }
    },
  },
};
</script>

<template>
  <section>
    <filters
      v-if="!projectPath"
      :value="filters"
      :group-path="groupPath"
      :error="hasQueryError"
      :show-update-popover="shouldShowUpdatePopover"
      @update-popover-hidden="shouldShowUpdatePopover = false"
      @keyup.enter="onFiltersChanged"
      @submit="onFiltersChanged"
    />

    <gl-alert v-if="hasQueryError" variant="danger" class="gl-my-3" :dismissible="false">
      {{
        s__(
          'ComplianceReport|Unable to load the compliance framework projects report. Refresh the page and try again.',
        )
      }}
    </gl-alert>

    <template v-else>
      <gl-alert v-if="projectPath" variant="info" :dismissible="false">
        <gl-sprintf
          :message="
            s__(
              'ComplianceReport|You are viewing the compliance centre for %{project}. To see information for all projects, go to %{linkStart}group%{linkEnd}.',
            )
          "
        >
          <template #project>{{ projectName }}</template>
          <template #link>
            <gl-link :href="groupComplianceCenterPath">{{ groupName }}</gl-link>
          </template>
        </gl-sprintf>
      </gl-alert>

      <projects-table
        :is-loading="isLoading"
        :projects="projects.list"
        :root-ancestor="rootAncestor"
        :project-path="projectPath"
        :group-path="groupPath"
        :has-filters="hasFilters"
        @updated="showUpdatePopoverIfNeeded"
      />

      <pagination
        v-if="showPagination"
        :is-loading="isLoading"
        :page-info="projects.pageInfo"
        :per-page="perPage"
        @prev="loadPrevPage"
        @next="loadNextPage"
        @page-size-change="onPageSizeChange"
      />
    </template>
  </section>
</template>
