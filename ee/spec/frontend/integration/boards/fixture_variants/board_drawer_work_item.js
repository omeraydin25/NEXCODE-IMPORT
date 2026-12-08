import base from 'test_fixtures/graphql/boards/drawer/integration/items/weighted/namespace_work_item.query.graphql.json';
import weightUnlicensed from 'test_fixtures/graphql/boards/drawer/integration/variants/namespace_work_item_weight_unlicensed.query.graphql.json';
import singleAssigneeUnlicensed from 'test_fixtures/graphql/boards/drawer/integration/variants/namespace_work_item_single_assignee_unlicensed.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

// The weighted card's work item, as the drawer loads it.
export default defineFixtureVariants({
  query: 'boardDrawerWorkItem',
  variants: {
    BASE: base,
    WEIGHT_UNLICENSED: weightUnlicensed,
    SINGLE_ASSIGNEE_UNLICENSED: singleAssigneeUnlicensed,
  },
});
