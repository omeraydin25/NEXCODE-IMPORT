import { pinia } from '~/pinia/instance';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  screen,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';
import { discussionsRootDataset } from './rest_endpoints';
import { findNote, mountMergeRequestNotesApp } from './test_setup';

const suggestionNote = restMergeRequestDiscussionsVariants.WITH_SUGGESTION.flatMap(
  ({ notes }) => notes,
).find(({ suggestions }) => suggestions?.length);

const findApplySuggestionToggle = () => {
  const note = findNote(suggestionNote);
  const dropdown = note ? within(note).queryByTestId('apply-suggestion-dropdown') : null;

  return dropdown ? within(dropdown).queryByTestId('base-dropdown-toggle') : null;
};

describe('Suggestion on the merge request overview', () => {
  setupBeforeEach(async () => {
    setQueryVariant(restMergeRequestDiscussionsVariants).withSuggestion();
    useLegacyDiffs(pinia).defaultSuggestionCommitMessage =
      'Apply suggestion to %{branch_name} in %{project_path}';
    await mountMergeRequestNotesApp();
    await waitForElement(findApplySuggestionToggle);
  });

  describe('when applying the suggestion', () => {
    beforeEach(async () => {
      await waitAndClick(findApplySuggestionToggle);
      // The panel is in the DOM while closed, so wait for it to open first.
      await waitForAssertion(() =>
        expect(findApplySuggestionToggle().getAttribute('aria-expanded')).toBe('true'),
      );
    });

    it('fills the default commit message from the values the page renders', () => {
      const { branch_name: branchName, project_path: projectPath } = JSON.parse(
        discussionsRootDataset.suggestionCommitMessageValues,
      );

      expect(
        screen.queryByPlaceholderText(`Apply suggestion to ${branchName} in ${projectPath}`),
      ).not.toBeNull();
    });
  });
});
