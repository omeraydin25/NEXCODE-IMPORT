import createWorkItemNoteBase from 'test_fixtures/graphql/work_items/integration/create_work_item_note.mutation.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';
import { setFixtureData } from 'ee_jest/integration/core/fixture_utils';

// The server interprets quick actions; the client only reads the resulting status.
export default defineFixtureVariants({
  query: 'createWorkItemNote',
  variants: {
    BASE: createWorkItemNoteBase,
    QUICK_ACTION_APPLIED: setFixtureData(createWorkItemNoteBase, 'messages', [
      'Applied the quick action.',
    ]),
  },
});
