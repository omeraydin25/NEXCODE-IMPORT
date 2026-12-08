<script>
import { captureException } from '~/sentry/sentry_browser_wrapper';
import { fetchPolicies } from '~/lib/graphql';
import getWorkforceHierarchiesQuery from '../graphql/workforce_hierarchies.query.graphql';
import WorkforceUnitPicker from './workforce_unit_picker.vue';

// 20 pages of 1,000 units. A larger tenant is cut short rather than loaded without end.
const MAX_UNIT_PAGES = 20;
// 10 pages of the default 100 hierarchies each, for the same reason.
const MAX_HIERARCHY_PAGES = 10;

export default {
  name: 'WorkforceUnitFilter',
  components: {
    WorkforceUnitPicker,
  },
  props: {
    // Selected unit GIDs.
    value: {
      type: Array,
      required: false,
      default: () => [],
    },
    // A previous load's `{ units, isComplete }`, so a remount does not fetch every page again.
    preloaded: {
      type: Object,
      required: false,
      default: null,
    },
  },
  // `ready` is emitted once the units load, carrying whether any hierarchy did, the units loaded
  // and whether the load was complete. A failed load emits only `error`, so the page can tell it
  // apart from no hierarchy.
  emits: ['input', 'ready', 'error'],
  data() {
    return {
      units: [],
      isLoading: true,
      isComplete: true,
    };
  },
  computed: {
    hasHierarchy() {
      return this.units.length > 0;
    },
    // Most users have no hierarchy, so the control is held back while loading unless a selection
    // is waiting to be shown; otherwise it would flash in and shift the filter bar.
    isShown() {
      return this.hasHierarchy || (this.isLoading && this.value.length > 0);
    },
  },
  async created() {
    if (this.preloaded) {
      this.units = this.preloaded.units;
      this.isComplete = this.preloaded.isComplete;
      this.isLoading = false;
      this.emitReady();
      return;
    }

    try {
      this.units = await this.loadUnits();
    } catch (error) {
      captureException(error);
      this.units = [];
      this.isLoading = false;
      this.$emit('error', error);
      return;
    }

    this.isLoading = false;
    this.emitReady();
  },
  methods: {
    emitReady() {
      this.$emit('ready', this.hasHierarchy, this.units, this.isComplete);
    },
    async loadUnits() {
      const units = [];
      let variables = {};
      let hierarchiesAfter = null;

      for (let pages = 1; ; pages += 1) {
        // eslint-disable-next-line no-await-in-loop
        const { data } = await this.$apollo.query({
          query: getWorkforceHierarchiesQuery,
          variables,
          fetchPolicy: fetchPolicies.NETWORK_ONLY,
        });
        const { workforceHierarchies } = data;
        const hierarchies = workforceHierarchies?.nodes ?? [];
        const cursors = (workforceHierarchies?.edges ?? []).map(({ cursor }) => cursor);
        const pageAfter = hierarchiesAfter;
        const pageInfo = workforceHierarchies?.pageInfo;
        // A page whose cursor did not advance repeats the one before, so its units are already listed.
        if (pages > 1 && pageInfo?.endCursor === hierarchiesAfter) break;

        // eslint-disable-next-line no-await-in-loop
        const perHierarchy = await Promise.all(
          hierarchies.map((hierarchy, index) =>
            this.loadAllUnits(hierarchy, index > 0 ? cursors[index - 1] : pageAfter),
          ),
        );
        units.push(...perHierarchy.flat());

        if (!pageInfo?.hasNextPage) break;

        if (pages >= MAX_HIERARCHY_PAGES) {
          captureException(
            new Error(`Workforce hierarchies span more than ${MAX_HIERARCHY_PAGES} pages`),
          );
          this.isComplete = false;
          break;
        }

        hierarchiesAfter = pageInfo.endCursor;
        variables = { hierarchiesAfter };
      }

      return units.map(({ id, name, parentId }) => ({ id, name, parentId }));
    },
    // Each hierarchy has its own unit cursor, so its later pages are requested for it alone:
    // `first: 1` after the cursor of the hierarchy before it.
    async loadAllUnits(hierarchy, hierarchiesAfter) {
      const { nodes } = hierarchy.units;
      let { pageInfo } = hierarchy.units;
      const units = [...nodes];

      for (let pages = 1; pageInfo.hasNextPage; pages += 1) {
        if (pages >= MAX_UNIT_PAGES) {
          captureException(new Error(`Workforce hierarchy ${hierarchy.id} has too many units`));
          this.isComplete = false;
          break;
        }

        // eslint-disable-next-line no-await-in-loop
        const { data } = await this.$apollo.query({
          query: getWorkforceHierarchiesQuery,
          variables: { hierarchiesFirst: 1, hierarchiesAfter, unitsAfter: pageInfo.endCursor },
          fetchPolicy: fetchPolicies.NETWORK_ONLY,
        });
        const [node] = data.workforceHierarchies?.nodes ?? [];
        if (node?.id !== hierarchy.id) break;

        // A cursor that does not advance would repeat the same page forever.
        if (node.units.pageInfo.endCursor === pageInfo.endCursor) break;

        units.push(...node.units.nodes);
        pageInfo = node.units.pageInfo;
      }

      return units;
    },
  },
};
</script>

<template>
  <workforce-unit-picker
    v-if="isShown"
    :items="units"
    :value="value"
    :loading="isLoading"
    data-testid="workforce-unit-filter"
    @input="$emit('input', $event)"
  />
</template>
