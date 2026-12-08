import autocompleteCommands from 'test_fixtures/rich_text_editor/integration/autocomplete_commands.json';
import autocompleteMembersVariants from './fixture_variants/autocomplete_members';
import autocompleteLabelsVariants from './fixture_variants/autocomplete_labels';
import autocompleteMilestonesVariants from './fixture_variants/autocomplete_milestones';
import autocompleteIssuesVariants from './fixture_variants/autocomplete_issues';
import autocompleteMergeRequestsVariants from './fixture_variants/autocomplete_merge_requests';
import autocompleteWikisVariants from './fixture_variants/autocomplete_wikis';
import uploadFileVariants from './fixture_variants/upload_file';

export const autocompleteSourceVariants = {
  members: autocompleteMembersVariants,
  labels: autocompleteLabelsVariants,
  milestones: autocompleteMilestonesVariants,
  issues: autocompleteIssuesVariants,
  merge_requests: autocompleteMergeRequestsVariants,
  wikis: autocompleteWikisVariants,
};

export const richTextEditorRestEndpoints = [
  ...Object.entries(autocompleteSourceVariants).map(([source, variants]) => ({
    name: variants.query,
    method: 'get',
    path: new RegExp(`/-/autocomplete_sources/${source}`),
    variants,
  })),
  {
    name: 'autocompleteCommands',
    method: 'get',
    path: /\/-\/autocomplete_sources\/commands/,
    response: autocompleteCommands,
  },
  {
    name: 'uploadFile',
    method: 'post',
    path: /\/uploads$/,
    variants: uploadFileVariants,
  },
];
