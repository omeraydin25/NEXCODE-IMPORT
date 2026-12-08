import { setQueryVariant, setUserSession } from 'ee_jest/integration/helpers/setup_utils';
import { getText, waitForElement, within } from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';
import {
  discussionCounterDatasetGuest,
  discussionCounterDatasetSignedOut,
  discussionsRootDatasetGuest,
  discussionsRootDatasetSignedOut,
} from './rest_endpoints';
import {
  findDiscussion,
  findNote,
  findThreadCounter,
  mountDiscussionCounter,
  mountMergeRequestNotesApp,
} from './test_setup';

const findResolvableDiscussion = (variant) => variant.find(({ resolvable }) => resolvable);

const mountAs = async ({ rootDataset, counterDataset }) => {
  await mountMergeRequestNotesApp({ dataset: rootDataset });
  mountDiscussionCounter(counterDataset);
};

describe('Resolving threads on the merge request overview', () => {
  describe("when a guest views someone else's merge request", () => {
    const discussion = findResolvableDiscussion(restMergeRequestDiscussionsVariants.GUEST);
    const [note] = discussion.notes;

    setupBeforeEach(async () => {
      setQueryVariant(restMergeRequestDiscussionsVariants).guest();
      await mountAs({
        rootDataset: discussionsRootDatasetGuest,
        counterDataset: discussionCounterDatasetGuest,
      });
      await waitForElement(() => findNote(note));
      await waitForElement(findThreadCounter);
    });

    it('hides the resolve button on the note', () => {
      expect(within(findNote(note)).queryByTestId('resolve-line-button')).toBeNull();
      expect(getText(findThreadCounter())).toContain('1 open thread');
    });

    it('hides the resolve button on the thread', async () => {
      const thread = findDiscussion(discussion);
      // Rendered for any viewer who can reply, so the check below can't pass on a missing thread.
      await waitForElement(() => within(thread).queryByTestId('discussion-with-resolve-btn'));

      expect(within(thread).queryByTestId('resolve-discussion-button')).toBeNull();
    });
  });

  describe('when signed out', () => {
    const discussion = findResolvableDiscussion(restMergeRequestDiscussionsVariants.SIGNED_OUT);
    const [note] = discussion.notes;

    setupBeforeEach(async () => {
      setUserSession(false);
      setQueryVariant(restMergeRequestDiscussionsVariants).signedOut();
      await mountAs({
        rootDataset: discussionsRootDatasetSignedOut,
        counterDataset: discussionCounterDatasetSignedOut,
      });
      await waitForElement(() => findNote(note));
      await waitForElement(findThreadCounter);
    });

    it('hides the resolve button on the note', () => {
      expect(within(findNote(note)).queryByTestId('resolve-line-button')).toBeNull();
      expect(getText(findThreadCounter())).toContain('1 open thread');
    });
  });
});
