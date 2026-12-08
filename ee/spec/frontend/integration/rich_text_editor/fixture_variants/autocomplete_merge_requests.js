import autocompleteMergeRequests from 'test_fixtures/rich_text_editor/integration/autocomplete_merge_requests.json';
import groupAutocompleteMergeRequests from 'test_fixtures/rich_text_editor/integration/group_autocomplete_merge_requests.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteMergeRequests',
  variants: {
    BASE: autocompleteMergeRequests,
    GROUP: groupAutocompleteMergeRequests,
  },
});
