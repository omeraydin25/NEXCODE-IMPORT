import { activateVariant, setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { getText, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';
import {
  findCommentField,
  findThreadCounter,
  mountDiscussionCounter,
  mountMergeRequestNotesApp,
} from './test_setup';

describe('Thread counter on the merge request overview', () => {
  describe('when there are no threads', () => {
    setupBeforeEach(async () => {
      setQueryVariant(restMergeRequestDiscussionsVariants).empty();
      await mountMergeRequestNotesApp();
      mountDiscussionCounter();
      await waitForElement(findCommentField);
    });

    it('hides the thread counter', () => {
      expect(findThreadCounter()).toBeNull();
    });
  });

  describe.each`
    threads               | variant          | text
    ${'one open thread'}  | ${'BASE'}        | ${'1 open thread'}
    ${'two open threads'} | ${'TWO_THREADS'} | ${'2 open threads'}
  `('when the merge request has $threads', ({ variant, text }) => {
    setupBeforeEach(async () => {
      activateVariant('restMergeRequestDiscussions', variant);
      await mountMergeRequestNotesApp();
      mountDiscussionCounter();
      await waitForElement(findThreadCounter);
    });

    it('shows the open thread count', () => {
      expect(getText(findThreadCounter())).toContain(text);
    });
  });
});
