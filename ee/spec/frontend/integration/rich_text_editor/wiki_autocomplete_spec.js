import Vue from 'vue';
import VueApollo from 'vue-apollo';
import projectWikiPage from 'test_fixtures/rich_text_editor/integration/project_wiki_page.html';
import groupWikiPage from 'test_fixtures/rich_text_editor/integration/group_wiki_page.html';
import projectWikiAutocompleteSources from 'test_fixtures/rich_text_editor/integration/project_wiki_autocomplete_sources.json';
import groupWikiAutocompleteSources from 'test_fixtures/rich_text_editor/integration/group_wiki_autocomplete_sources.json';
import { capturedRequests } from 'ee_jest/integration/core/operation_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { autocompleteSourceVariants } from 'ee_jest/integration/rich_text_editor/rest_endpoints';
import {
  typeInContentEditor,
  useWikiEditHost,
} from 'ee_jest/integration/rich_text_editor/test_setup';
import {
  describeAutocompleteSuggestions,
  useAutocompleteSetup,
  waitForSuggestion,
} from 'ee_jest/integration/rich_text_editor/autocomplete_shared_examples';

Vue.use(VueApollo);

const useAutocompleteResponses = (variant) => {
  beforeEach(() => {
    Object.values(autocompleteSourceVariants).forEach((variants) =>
      setQueryVariant(variants)[variant](),
    );
  });
};

describe.each`
  host         | page               | autocompleteSources               | responses  | references
  ${'project'} | ${projectWikiPage} | ${projectWikiAutocompleteSources} | ${'base'}  | ${{ '!': '!1', '#': '#1', '%': '%"My Cool Milestone"', '~': '~"My Cool Label"' }}
  ${'group'}   | ${groupWikiPage}   | ${groupWikiAutocompleteSources}   | ${'group'} | ${{ '!': 'cool-project!1', '#': 'cool-project#1', '%': '%"My Cool Milestone"', '~': '~"My Cool Label"' }}
`(
  'Rich text editor - autocomplete on a $host wiki',
  ({ page, autocompleteSources, responses, references }) => {
    useWikiEditHost({ page, autocompleteSources });
    useAutocompleteResponses(responses);
    useAutocompleteSetup();

    describe('when a member is mentioned', () => {
      beforeEach(async () => {
        typeInContentEditor('@a');
        await waitForSuggestion('abc123');
      });

      it('requests members for the wiki', () => {
        const requested = new URL(capturedRequests.autocompleteMembers.at(-1).url);

        expect(requested.searchParams.get('type')).toBe('Wiki');
      });
    });

    describeAutocompleteSuggestions({ dataSources: autocompleteSources, references });
  },
);
