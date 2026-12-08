import { pinia } from '~/pinia/instance';
import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import { camelizeKeys } from '~/lib/utils/object_utils';
import { UPDATE_COMMENT_FORM } from '~/notes/i18n';
import TaskList from '~/task_list';
import CommitTimeline from '~/rapid_diffs/app/discussions/timeline.vue';
import { commitDiffDiscussionsStore as store } from '~/rapid_diffs/stores/instances/commit_discussions';
import { fullMount, within } from 'ee_jest/integration/helpers/test_helpers';
import { appData as recordedAppData, plainNote } from './rest_endpoints';

// Mirrors `#initDiscussions` in app/assets/javascripts/rapid_diffs/commit_app.js and
// `initTimeline` in app/assets/javascripts/rapid_diffs/app/init_timeline.js, fed the
// app data the commit page renders.
export async function mountCommitTimeline() {
  const appData = camelizeKeys(recordedAppData);

  // Reactions are matched to `gon.current_user_id`. The harness default comes from another
  // fixture run, whose id can clash with a recorded reaction's user, so sign in as the author.
  window.gon.current_user_id = plainNote.author.id;

  store.setDiscussionsEndpoint(appData.discussionsEndpoint);
  const {
    data: { discussions },
  } = await axios.get(appData.discussionsEndpoint);
  store.setInitialDiscussions(discussions);

  const wrapper = fullMount(CommitTimeline, {
    global: { plugins: [pinia] },
    // VTU stubs <transition>, which skips the hooks BModal needs to finish opening, so the
    // delete confirmation (`confirmAction`) never becomes clickable on the Vue 3 lane.
    // Real transitions complete instantly in jsdom.
    stubs: { transition: false, 'transition-group': false },
    // On the page, TaskList is scoped to the `[data-rapid-diffs]` app root around the timeline.
    attrs: { 'data-rapid-diffs': '' },
    provide: {
      store,
      userPermissions: appData.userPermissions,
      endpoints: {
        discussions: appData.discussionsEndpoint,
        previewMarkdown: appData.previewMarkdownEndpoint,
        markdownDocs: appData.markdownDocsPath,
        register: appData.registerPath,
        signIn: appData.signInPath,
        reportAbuse: appData.reportAbusePath,
      },
      noteableType: appData.noteableType,
    },
  });

  // A new instance disables the previous test's one, so its document listener doesn't stack.
  // eslint-disable-next-line no-new
  new TaskList({
    dataType: 'note',
    fieldName: 'note',
    selector: '[data-rapid-diffs]',
    onSuccess: ({ id, note }) => {
      store.updateNoteTextById(id, note);
    },
    onError: (error) => {
      createAlert({ message: UPDATE_COMMENT_FORM.defaultError, error });
    },
  });

  return wrapper;
}

export const findNotes = () => document.querySelectorAll('[data-testid="noteable-note-container"]');

export const findNote = (note) => document.getElementById(`note_${note.id}`);

export const findInNote = (note) => within(findNote(note));

export const findNoteText = (note) => findNote(note).querySelector('.md');

export const findEditField = (note) => findNote(note)?.querySelector('textarea[name="note[note]"]');

export const findTaskCheckbox = (note) => findNote(note).querySelector('.task-list-item-checkbox');
