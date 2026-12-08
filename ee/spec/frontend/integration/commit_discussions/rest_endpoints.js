import { join } from 'node:path';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import { UNCHECKED_TASK } from 'ee_jest/integration/helpers/markdown_constants';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/commit_discussions/integration/');

const { appData, discussions, updateNote, toggleTaskOnFirstTaskNote, toggleTaskOnSecondTaskNote } =
  loadFixturesMap(FIXTURES_PATH);

export { appData, updateNote };

const notes = discussions.discussions.flatMap((discussion) => discussion.notes);
const findNoteById = (id) => notes.find((note) => note.id === String(id));

export const plainNote = notes.find((note) => !note.note.includes(UNCHECKED_TASK));
export const taskNotes = notes.filter((note) => note.note.includes(UNCHECKED_TASK));
export const toggleAwardRequestName = (note) => `toggleAwardOnCommitNote${note.id}`;

export const commitDiscussionsRestEndpoints = [
  {
    name: 'commitDiscussions',
    method: 'get',
    path: appData.discussions_endpoint,
    response: discussions,
  },
  {
    name: 'updateCommitNote',
    method: 'put',
    path: findNoteById(updateNote.note.id).path,
    response: updateNote,
  },
  // TaskList sends each toggle to the note's own path, and the response's `id` tells it
  // which note to update in the store, so each recorded response is served on its note.
  ...[toggleTaskOnFirstTaskNote, toggleTaskOnSecondTaskNote].map((response) => ({
    name: `toggleTaskOnCommitNote${response.id}`,
    method: 'patch',
    path: findNoteById(response.id).path,
    response,
  })),
  // ToggleAwardEmoji#toggle_award_emoji answers `{ ok: true }`; the store toggles the award itself.
  ...notes.map((note) => ({
    name: toggleAwardRequestName(note),
    method: 'post',
    path: note.toggle_award_path,
    response: { ok: true },
  })),
  // NotesController#destroy answers with an empty `head :ok`.
  ...notes.map((note) => ({
    name: `destroyCommitNote${note.id}`,
    method: 'delete',
    path: note.path,
    response: null,
  })),
];
