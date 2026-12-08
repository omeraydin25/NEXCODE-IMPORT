import autocompleteIssues from 'test_fixtures/rich_text_editor/integration/autocomplete_issues.json';
import groupAutocompleteIssues from 'test_fixtures/rich_text_editor/integration/group_autocomplete_issues.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteIssues',
  variants: {
    BASE: autocompleteIssues,
    GROUP: groupAutocompleteIssues,
  },
});
