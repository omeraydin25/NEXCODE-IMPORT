import { parseBoolean } from '@gitlab/frontend-utils';
import { getCookie, setCookie } from '~/lib/utils/common_utils';
import { getLocationHash } from '~/lib/utils/url_utility';
import { getStorageValue, removeStorageValue } from '~/lib/utils/local_storage';
import {
  ASC,
  DESC,
  MR_DISCUSSIONS_SORT_COOKIE_NAME,
  MR_DISCUSSIONS_SORT_STORAGE_KEY,
} from '~/notes/constants';
import initCherryPickCommitModal from '~/projects/commit/init_cherry_pick_commit_modal';
import initRevertCommitModal from '~/projects/commit/init_revert_commit_modal';
import { useNotes } from '~/notes/store/legacy_notes';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { useMrNotes } from '~/mr_notes/store/legacy_mr_notes';
import types from '~/mr_notes/stores/mutation_types';
import { pinia } from '~/pinia/instance';
import MergeRequest from '../merge_request';
import { initMrStateLazyLoad } from './init_state_lazy_load';

// The server reads the cookie to build the startup call for the first discussions page
function getDiscussionsSortDirection() {
  const cookie = getCookie(MR_DISCUSSIONS_SORT_COOKIE_NAME);
  if (cookie) return cookie === DESC ? DESC : ASC;

  // Move the direction that older versions saved in localStorage
  const stored = getStorageValue(MR_DISCUSSIONS_SORT_STORAGE_KEY, true);
  if (!stored.exists) return ASC;

  const direction = stored.value === DESC ? DESC : ASC;
  setCookie(MR_DISCUSSIONS_SORT_COOKIE_NAME, direction);
  removeStorageValue(MR_DISCUSSIONS_SORT_STORAGE_KEY);
  return direction;
}

export function setupNotesState(notesDataset) {
  const noteableData = JSON.parse(notesDataset.noteableData);
  noteableData.noteableType = notesDataset.noteableType;
  noteableData.targetType = notesDataset.targetType;
  noteableData.discussion_locked = parseBoolean(notesDataset.isLocked);
  noteableData.archived = parseBoolean(notesDataset.archived);
  const notesData = JSON.parse(notesDataset.notesData);
  const currentUserData = JSON.parse(notesDataset.currentUserData);

  useNotes().setNotesData(notesData);
  useNotes().setNoteableData(noteableData);
  useNotes().setUserData(currentUserData);
  useNotes().setTargetNoteHash(getLocationHash());
  useMrNotes(pinia)[types.SET_MR_METADATA](JSON.parse(notesDataset.suggestionCommitMessageValues));

  useNotes().setDiscussionSortDirection({ direction: getDiscussionsSortDirection() });
}

export default function initMrNotes(createRapidDiffsApp) {
  const discussionsEl = document.getElementById('js-vue-mr-discussions');
  setupNotesState(discussionsEl.dataset);
  const rapidDiffsEl = document.querySelector('[data-rapid-diffs]');
  if (rapidDiffsEl) {
    const appData = JSON.parse(rapidDiffsEl.dataset.appData);
    useLegacyDiffs(pinia).$patch({
      projectPath: appData.project_path,
      defaultSuggestionCommitMessage: appData.default_suggestion_commit_message,
    });
  }

  const mrShowNode = document.querySelector('.merge-request');
  const mergeRequest = new MergeRequest({
    action: mrShowNode.dataset.mrAction,
    createRapidDiffsApp,
  });

  initMrStateLazyLoad();

  document.addEventListener('merged:UpdateActions', () => {
    initRevertCommitModal('i_code_review_post_merge_submit_revert_modal');
    initCherryPickCommitModal('i_code_review_post_merge_submit_cherry_pick_modal');
  });

  return mergeRequest;
}
