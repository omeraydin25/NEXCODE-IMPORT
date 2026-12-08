import { createTestingPinia } from '@pinia/testing';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import initNotesApp from '~/notes/index';
import { useNotes } from '~/notes/store/legacy_notes';

jest.mock('~/pinia/instance', () => {
  // eslint-disable-next-line global-require
  const { createPinia } = require('pinia');
  return { pinia: createPinia() };
});

jest.mock('~/notes/components/notes_app.vue', () => ({
  name: 'NotesApp',
  props: ['noteableData', 'notesData'],
  render(h) {
    return h('div', { attrs: { 'data-testid': 'mock-notes-app' } }, this.noteableData.noteableType);
  },
}));

const findNotesApp = () => document.querySelector('[data-testid="mock-notes-app"]');

describe('initNotesApp', () => {
  beforeEach(() => {
    createTestingPinia();
    useNotes().fetchNotes.mockResolvedValue();

    const dataset = {
      'data-current-user-data': JSON.stringify({ id: 1, username: 'root' }),
      'data-noteable-data': JSON.stringify({ id: 1 }),
      'data-noteable-type': 'Issue',
      'data-notes-data': JSON.stringify({}),
      'data-new-comment-template-paths': JSON.stringify([]),
    };
    const attrs = Object.entries(dataset)
      .map(([key, value]) => `${key}='${value}'`)
      .join(' ');

    setHTMLFixture(`<div id="js-vue-notes" ${attrs}></div>`);
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it('renders the notes app with the noteable data', () => {
    initNotesApp();

    expect(findNotesApp().textContent).toBe('Issue');
  });
});
