import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { waitAndClick, waitForElement, within } from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';
import { findDiscussion, findNote, mountMergeRequestNotesApp } from './test_setup';

const resolvedDiscussion = restMergeRequestDiscussionsVariants.RESOLVED.find(
  ({ resolved }) => resolved,
);
const [resolvedNote] = resolvedDiscussion.notes;

const findRepliesToggle = () => {
  const discussion = findDiscussion(resolvedDiscussion);

  return discussion ? within(discussion).queryByTestId('replies-toggle') : null;
};

const findLoadedDiffLines = () =>
  findDiscussion(resolvedDiscussion)?.querySelector('.line_holder:not(.line-holder-placeholder)') ??
  null;

describe('Resolved thread on the merge request overview', () => {
  setupBeforeEach(async () => {
    setQueryVariant(restMergeRequestDiscussionsVariants).resolved();
    await mountMergeRequestNotesApp();
    await waitForElement(findRepliesToggle);
  });

  it('starts collapsed', () => {
    expect(findNote(resolvedNote)).toBeNull();
  });

  describe('when the thread is toggled', () => {
    beforeEach(async () => {
      await waitAndClick(findRepliesToggle);
    });

    it('shows the resolved thread', async () => {
      await waitForElement(() => findNote(resolvedNote));
    });

    it('renders the table in the lazy-loaded diff thread', async () => {
      await waitForElement(findLoadedDiffLines);

      const note = findNote(resolvedNote);

      expect(note.querySelectorAll('.line_holder')).toHaveLength(0);
      expect(note.querySelectorAll('tr')).toHaveLength(2);
    });
  });
});
