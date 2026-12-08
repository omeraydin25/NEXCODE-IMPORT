<script>
import { GlLink, GlLoadingIcon } from '@gitlab/ui';
import { get, uniq } from 'lodash-es';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPE_ORGANIZATION } from '~/graphql_shared/constants';
import { projectPath } from '~/lib/utils/path_helpers/project';
import { n__, s__ } from '~/locale';
import getGroupProjects from 'ee/security_orchestration/graphql/queries/get_group_projects.query.graphql';
import getOrganizationProjects from '../../graphql/get_organization_projects.query.graphql';
import { deserializeScope } from '../editor/serializer';
import SummarySection from './summary_section.vue';

export default {
  name: 'PolicyScopeSection',
  components: {
    GlLink,
    GlLoadingIcon,
    SummarySection,
  },
  inject: {
    organizationId: { default: '' },
  },
  props: {
    policyScope: {
      type: Object,
      required: false,
      default: null,
    },
    // The owning group, not the viewed one: an inherited policy can select
    // projects outside the group the page is viewed from.
    groupPath: {
      type: String,
      required: false,
      default: '',
    },
  },
  data() {
    return {
      projects: [],
      projectsFailed: false,
    };
  },
  apollo: {
    projects: {
      query() {
        return this.isOrganizationLevel ? getOrganizationProjects : getGroupProjects;
      },
      variables() {
        return {
          ...(this.isOrganizationLevel
            ? { id: convertToGraphQLId(TYPE_ORGANIZATION, this.organizationId) }
            : { fullPath: this.groupPath }),
          projectIds: this.projectIds,
        };
      },
      skip() {
        return !this.projectIds.length;
      },
      update(data) {
        const responsePath = this.isOrganizationLevel ? 'organization.projects' : 'group.projects';

        return get(data, responsePath)?.nodes ?? [];
      },
      error(error) {
        Sentry.captureException(error);
        this.projectsFailed = true;
      },
    },
  },
  computed: {
    isOrganizationLevel() {
      return !this.groupPath;
    },
    projectIds() {
      return uniq(deserializeScope(this.policyScope).projects.map(({ id }) => id));
    },
    loading() {
      return this.$apollo.queries.projects.loading;
    },
    allProjectsHelp() {
      return this.isOrganizationLevel
        ? s__('PolicyStore|Every project in this organization, including newly created ones')
        : s__('PolicyStore|Every project in this group, including newly created ones');
    },
    // A project the viewer cannot read, a deleted one, or one past the lookup's
    // first page all come back as nothing, so the copy does not name a cause.
    hiddenCount() {
      return this.projectIds.length - this.projects.length;
    },
    hiddenLabel() {
      return n__(
        'PolicyStore|%d project not shown',
        'PolicyStore|%d projects not shown',
        this.hiddenCount,
      );
    },
  },
  methods: {
    projectPath,
  },
};
</script>

<template>
  <summary-section :label="s__('PolicyStore|Applied scope')" testid="scope">
    <p class="gl-mb-3 gl-text-sm gl-text-subtle">
      {{ s__('PolicyStore|How this policy determines which projects it applies to.') }}
    </p>

    <template v-if="!projectIds.length">
      <p class="gl-mb-1 gl-font-semibold" data-testid="scope-all">
        {{ s__('PolicyStore|All projects') }}
      </p>
      <p class="gl-mb-0 gl-text-sm gl-text-subtle">{{ allProjectsHelp }}</p>
    </template>

    <gl-loading-icon v-else-if="loading" size="md" data-testid="scope-loading" />

    <template v-else>
      <p class="gl-mb-3 gl-font-semibold" data-testid="scope-specific">
        {{ n__('%d project', '%d projects', projectIds.length) }}
      </p>
      <p v-if="projectsFailed" class="gl-mb-0 gl-text-subtle" data-testid="scope-projects-failed">
        {{ s__('PolicyStore|The projects in this scope could not be loaded.') }}
      </p>
      <ul v-else class="gl-m-0 gl-flex gl-list-none gl-flex-col gl-gap-3 gl-p-0">
        <li v-for="project in projects" :key="project.id" data-testid="scope-project">
          <gl-link :href="projectPath(project.fullPath)" class="gl-font-semibold">
            {{ project.name }}
          </gl-link>
          <span class="gl-block gl-text-sm gl-text-subtle">{{ project.fullPath }}</span>
        </li>
        <li v-if="hiddenCount > 0" class="gl-text-subtle" data-testid="scope-hidden-projects">
          {{ hiddenLabel }}
        </li>
      </ul>
    </template>
  </summary-section>
</template>
