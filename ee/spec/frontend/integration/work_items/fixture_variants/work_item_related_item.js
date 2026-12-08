import workItemRelatedItemBase from 'test_fixtures/graphql/work_items/integration/work_item_related_item.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';
import { setFixtureData } from 'ee_jest/integration/core/fixture_utils';

// The create page takes its namespace from the related item's reference. Point that reference
// at the namespace the suite's fixtures are recorded for, so the form's queries match them.
const sameNamespaceReference = workItemRelatedItemBase.data.workItem.reference.replace(
  /^.*#/,
  'gitlab-org/gitlab#',
);

export const RELATED_ITEM_SHORT_REFERENCE = `#${workItemRelatedItemBase.data.workItem.reference.split('#').pop()}`;

export default defineFixtureVariants({
  query: 'workItemRelatedItem',
  variants: {
    BASE: workItemRelatedItemBase,
    IN_CURRENT_NAMESPACE: setFixtureData(
      workItemRelatedItemBase,
      'reference',
      sameNamespaceReference,
    ),
  },
});
