import autocompleteMembers from 'test_fixtures/rich_text_editor/integration/autocomplete_members.json';
import groupAutocompleteMembers from 'test_fixtures/rich_text_editor/integration/group_autocomplete_members.json';
import autocompleteMembersLongName from 'test_fixtures/rich_text_editor/integration/autocomplete_members_long_name.json';
import groupAutocompleteMembersLongName from 'test_fixtures/rich_text_editor/integration/group_autocomplete_members_long_name.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteMembers',
  variants: {
    BASE: autocompleteMembers,
    GROUP: groupAutocompleteMembers,
    LONG_NAME: autocompleteMembersLongName,
    GROUP_LONG_NAME: groupAutocompleteMembersLongName,
  },
});
