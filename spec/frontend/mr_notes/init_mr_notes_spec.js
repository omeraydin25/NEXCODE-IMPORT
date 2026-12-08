import { createTestingPinia } from '@pinia/testing';
import { getCookie, removeCookie, setCookie } from '~/lib/utils/common_utils';
import { setupNotesState } from '~/mr_notes/init_mr_notes';
import { useNotes } from '~/notes/store/legacy_notes';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { globalAccessorPlugin } from '~/pinia/plugins';
import {
  MR_DISCUSSIONS_SORT_COOKIE_NAME,
  MR_DISCUSSIONS_SORT_STORAGE_KEY,
} from '~/notes/constants';

describe('setupNotesState', () => {
  const dataset = {
    noteableData: '{}',
    notesData: '{}',
    currentUserData: '{}',
    isLocked: 'false',
    archived: 'false',
    suggestionCommitMessageValues: '{}',
  };

  beforeEach(() => {
    createTestingPinia({ plugins: [globalAccessorPlugin] });
    useLegacyDiffs();
  });

  afterEach(() => {
    removeCookie(MR_DISCUSSIONS_SORT_COOKIE_NAME);
    localStorage.removeItem(MR_DISCUSSIONS_SORT_STORAGE_KEY);
  });

  it('sets the sort direction from the cookie', () => {
    setCookie(MR_DISCUSSIONS_SORT_COOKIE_NAME, 'desc');

    setupNotesState(dataset);

    expect(useNotes().setDiscussionSortDirection).toHaveBeenCalledWith({ direction: 'desc' });
  });

  it('moves the sort direction from localStorage to the cookie', () => {
    localStorage.setItem(MR_DISCUSSIONS_SORT_STORAGE_KEY, 'desc');

    setupNotesState(dataset);

    expect(useNotes().setDiscussionSortDirection).toHaveBeenCalledWith({ direction: 'desc' });
    expect(getCookie(MR_DISCUSSIONS_SORT_COOKIE_NAME)).toBe('desc');
    expect(localStorage.getItem(MR_DISCUSSIONS_SORT_STORAGE_KEY)).toBeNull();
  });

  it('uses ascending order when no direction is saved', () => {
    setupNotesState(dataset);

    expect(useNotes().setDiscussionSortDirection).toHaveBeenCalledWith({ direction: 'asc' });
  });
});
