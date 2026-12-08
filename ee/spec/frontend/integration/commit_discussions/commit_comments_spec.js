import {
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElementToBeNull,
  waitForModalConfirm,
} from 'ee_jest/integration/helpers/test_helpers';
import { expectGraphQLCalls, snapshotRequests } from 'ee_jest/integration/core/operation_helpers';
import { CHECKED_TASK } from 'ee_jest/integration/helpers/markdown_constants';
import { plainNote, taskNotes, toggleAwardRequestName, updateNote } from './rest_endpoints';
import {
  findEditField,
  findInNote,
  findNote,
  findNoteText,
  findNotes,
  findTaskCheckbox,
  mountCommitTimeline,
} from './test_setup';

describe('Comments on the commit page', () => {
  const editedText = updateNote.note.note;

  const startEditing = (note) =>
    waitAndClick(() => findInNote(note).queryByTestId('note-edit-button'));

  setupBeforeEach(async () => {
    await mountCommitTimeline();

    await waitForAssertion(() => {
      expect(findNotes()).toHaveLength(3);
    });
  });

  describe('when a comment is being edited', () => {
    beforeEach(async () => {
      await startEditing(plainNote);
    });

    it('links to the Markdown help page', async () => {
      await waitForAssertion(() => {
        const helpLink = findInNote(plainNote).getByRole('link', { name: 'Markdown is supported' });

        expect(helpLink.getAttribute('href')).toBe('/help/user/markdown.md');
      });
    });
  });

  describe('when a comment is edited', () => {
    beforeEach(async () => {
      await startEditing(plainNote);
      await waitAndSetValue(() => findEditField(plainNote), editedText);
      findInNote(plainNote).getByRole('button', { name: 'Save comment' }).click();
    });

    it('shows the saved text and closes the form', async () => {
      await waitForAssertion(() => {
        expect(getText(findNoteText(plainNote))).toBe(editedText);
        expect(findEditField(plainNote)).toBe(null);
      });
    });
  });

  describe('when a comment is deleted', () => {
    beforeEach(async () => {
      await waitAndClick(() =>
        findInNote(plainNote).queryByRole('button', { name: 'More actions' }),
      );
      await waitAndClick(() => findInNote(plainNote).queryByText('Delete comment'));
      await waitForModalConfirm();
    });

    it('removes only that comment', async () => {
      await waitForElementToBeNull(() => findNote(plainNote));

      expect(findNotes()).toHaveLength(2);
    });
  });

  describe('reactions', () => {
    it('shows the add reaction button on every comment', () => {
      [plainNote, ...taskNotes].forEach((note) => {
        expect(findInNote(note).queryByTestId('note-emoji-button')).not.toBe(null);
      });
    });

    describe('when an existing reaction on a comment is clicked', () => {
      const findAwardButton = (note) => findInNote(note).queryByTestId('award-button');
      const findAwardCount = (note) => findAwardButton(note).querySelector('.js-counter');

      let baselineRequests;

      beforeEach(() => {
        baselineRequests = snapshotRequests();
        findAwardButton(plainNote).click();
      });

      it('adds the vote to that comment only', async () => {
        await waitForAssertion(() => {
          expect(getText(findAwardCount(plainNote))).toBe('2');
        });

        taskNotes.forEach((note) => {
          expect(findAwardButton(note)).toBe(null);
        });
        // The store updates the award locally, so only the request shows which note was toggled.
        expectGraphQLCalls(baselineRequests, {
          expect: [toggleAwardRequestName(plainNote)],
          forbid: taskNotes.map((note) => toggleAwardRequestName(note)),
        });
      });
    });
  });

  describe('task lists', () => {
    const toggleTask = async (note) => {
      findTaskCheckbox(note).click();

      // TaskList disables the checkboxes while the update is in flight.
      await waitForAssertion(() => {
        expect(findTaskCheckbox(note).disabled).toBe(false);
      });
    };

    it('renders the tasks unchecked and checkable', () => {
      taskNotes.forEach((note) => {
        expect(findTaskCheckbox(note).checked).toBe(false);
        expect(findTaskCheckbox(note).disabled).toBe(false);
      });
    });

    describe('when the task on each comment is checked in turn', () => {
      beforeEach(async () => {
        await toggleTask(taskNotes[0]);
        await toggleTask(taskNotes[1]);
      });

      it('keeps both tasks checked', () => {
        taskNotes.forEach((note) => {
          expect(findTaskCheckbox(note).checked).toBe(true);
        });
      });

      it.each([0, 1])('saves the checked task to comment %i', async (index) => {
        const note = taskNotes[index];

        await startEditing(note);

        await waitForAssertion(() => {
          expect(findEditField(note).value).toContain(`${CHECKED_TASK} Task 1`);
        });
      });
    });
  });
});
