import autocompleteMilestones from 'test_fixtures/rich_text_editor/integration/autocomplete_milestones.json';
import groupAutocompleteMilestones from 'test_fixtures/rich_text_editor/integration/group_autocomplete_milestones.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'autocompleteMilestones',
  variants: {
    BASE: autocompleteMilestones,
    GROUP: groupAutocompleteMilestones,
  },
});
