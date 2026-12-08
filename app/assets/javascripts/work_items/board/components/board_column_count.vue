<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { normalizeRender } from '~/lib/utils/vue3compat/normalize_render';
import getWorkItemsCountOnlyQuery from 'ee_else_ce/work_items/list/graphql/get_work_items_count_only.query.graphql';
import boardColumnTotalsQuery from 'ee_else_ce/work_items/board/graphql/board_column_totals_query';
import { boardColumnCountVariables } from '../utils';

// With `withTotals`, the EE totals query returns the count and the weight together.
const readTotals = (data) => {
  const workItems = data?.namespace?.workItems;
  if (!workItems?.timeLimitedTotals) {
    return { count: workItems?.timeLimitedCount ?? null, weight: null };
  }

  const { count, weight } = workItems.timeLimitedTotals;
  // `weight` is a BigInt, which the API encodes as a string.
  return { count, weight: weight === null ? null : Number(weight) };
};

// Renders nothing. Runs one group's count query and reports the result
// upward, so board_view can tell which groups are empty.
export default normalizeRender({
  name: 'BoardColumnCount',
  props: {
    value: {
      type: Object,
      required: true,
    },
    strategy: {
      type: Object,
      required: true,
    },
    rootPageFullPath: {
      type: String,
      required: true,
    },
    baseQueryVariables: {
      type: Object,
      required: true,
    },
    withTotals: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  data() {
    return {
      totalCount: 0,
    };
  },
  computed: {
    countQueryVariables() {
      return boardColumnCountVariables({
        rootPageFullPath: this.rootPageFullPath,
        baseQueryVariables: this.baseQueryVariables,
        groupFilter: this.strategy.groupFilter(this.value),
      });
    },
  },
  apollo: {
    totalCount() {
      return {
        query() {
          return this.withTotals ? boardColumnTotalsQuery : getWorkItemsCountOnlyQuery;
        },
        variables() {
          return this.countQueryVariables;
        },
        update(data) {
          return readTotals(data).count;
        },
        result({ data, error }) {
          if (error) {
            return;
          }
          this.$emit('change', { valueId: this.value.id, ...readTotals(data) });
        },
        error(error) {
          Sentry.captureException(error);
          // An unknown count must not hide a group that might not be empty.
          this.$emit('change', { valueId: this.value.id, count: null, weight: null });
        },
      };
    },
  },
  render() {
    return null;
  },
});
</script>
