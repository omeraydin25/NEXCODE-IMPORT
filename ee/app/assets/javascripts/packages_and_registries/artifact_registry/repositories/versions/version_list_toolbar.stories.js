import VersionListToolbar from './version_list_toolbar.vue';

export default {
  component: VersionListToolbar,
  title: 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_toolbar',
};

const Template =
  ({ searchable, filters = {} }) =>
  () => ({
    components: { VersionListToolbar },
    provide: {
      organizationGid: 'gid://gitlab/Organizations::Organization/1',
    },
    data() {
      return {
        searchable,
        filters: { moreThanDays: null, lessThanDays: null, search: null, ...filters },
        applied: null,
      };
    },
    template: `
      <div>
        <version-list-toolbar
          :filters="filters"
          :searchable="searchable"
          @apply-filters="applied = $event"
        />
        <pre v-if="applied" class="gl-mt-5" data-testid="applied-filters">{{ applied }}</pre>
      </div>`,
  });

export const Versions = Template({ searchable: true });

export const Manifests = Template({ searchable: false });

export const VersionsWithAppliedFilters = Template({
  searchable: true,
  filters: { moreThanDays: 30, lessThanDays: 90, search: 'rc' },
});
