import autocompleteLabels from 'test_fixtures/rich_text_editor/integration/autocomplete_labels.json';
import groupAutocompleteLabels from 'test_fixtures/rich_text_editor/integration/group_autocomplete_labels.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteLabels',
  variants: {
    BASE: autocompleteLabels,
    GROUP: groupAutocompleteLabels,
  },
});
