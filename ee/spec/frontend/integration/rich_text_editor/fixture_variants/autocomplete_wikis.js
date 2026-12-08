import autocompleteWikis from 'test_fixtures/rich_text_editor/integration/autocomplete_wikis.json';
import groupAutocompleteWikis from 'test_fixtures/rich_text_editor/integration/group_autocomplete_wikis.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteWikis',
  variants: {
    BASE: autocompleteWikis,
    GROUP: groupAutocompleteWikis,
  },
});
