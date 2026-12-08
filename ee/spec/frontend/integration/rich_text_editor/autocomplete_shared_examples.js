/* eslint-disable jest/no-export */
import { setupBeforeEach } from '@gitlab/frontend-tests/integration/setup-budget';
import emojis from 'public/-/emojis/4/emojis.json';
import { initEmojiMock } from 'helpers/emoji';
import { capturedRequests } from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  screen,
  waitForAssertion,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findContentEditor,
  findMarkdownTextarea,
  findSerializedMarkdown,
  pressKey,
  switchToPlainText,
  switchToRichText,
  typeInContentEditor,
  waitForFocus,
} from 'ee_jest/integration/rich_text_editor/test_setup';

export const findSuggestionsDropdown = () => {
  const dropdown = screen.queryByTestId('content-editor-suggestions-dropdown');
  return dropdown?.closest('[data-tippy-root]').style.visibility === 'hidden' ? null : dropdown;
};

export const waitForSuggestion = (text) =>
  waitForAssertion(() => {
    expect(getText(findSuggestionsDropdown())).toContain(text);
  });

export const waitForEditorText = (text) =>
  waitForAssertion(() => {
    expect(getText(findContentEditor())).toContain(text);
  });

export const prepareAutocomplete = async () => {
  await initEmojiMock(emojis);
  await switchToRichText();
  await waitForFocus(findContentEditor);
};

export const useAutocompleteSetup = () => {
  setupBeforeEach(prepareAutocomplete);
};

export const describeAutocompleteSuggestions = ({ dataSources, references }) => {
  const expectLastRequestTo = (operation, source) => {
    const requested = new URL(capturedRequests[operation].at(-1).url);

    expect(requested.pathname).toBe(new URL(dataSources[source], requested.origin).pathname);
  };

  describe('when a member is mentioned', () => {
    beforeEach(async () => {
      typeInContentEditor('@a');
      await waitForSuggestion('abc123');
    });

    it('requests members from the members source', () => {
      expectLastRequestTo('autocompleteMembers', 'members');
    });

    describe('when the rest of the username is typed and Enter is pressed', () => {
      beforeEach(async () => {
        typeInContentEditor('bc');
        await waitForSuggestion('abc123');
        pressKey('Enter');
      });

      it('inserts the mention and closes the suggestions', async () => {
        await waitForElementToBeNull(findSuggestionsDropdown);

        expect(getText(findContentEditor())).toContain('@abc123');
      });
    });
  });

  describe.each`
    trigger | operation                      | source             | suggestion
    ${'!'}  | ${'autocompleteMergeRequests'} | ${'mergeRequests'} | ${'My Cool Merge Request'}
    ${'#'}  | ${'autocompleteIssues'}        | ${'issues'}        | ${'My Cool Linked Issue'}
    ${'%'}  | ${'autocompleteMilestones'}    | ${'milestones'}    | ${'My Cool Milestone'}
    ${'~'}  | ${'autocompleteLabels'}        | ${'labels'}        | ${'My Cool Label'}
  `('when $trigger is typed', ({ trigger, operation, source, suggestion }) => {
    beforeEach(async () => {
      typeInContentEditor(trigger);
      await waitForSuggestion(suggestion);
    });

    it(`requests suggestions from the ${source} source`, () => {
      expectLastRequestTo(operation, source);
    });

    describe('when the suggestion is chosen with the keyboard', () => {
      beforeEach(() => {
        pressKey('ArrowDown');
        pressKey('Enter');
      });

      it('inserts the reference', async () => {
        await waitForElementToBeNull(findSuggestionsDropdown);

        await waitForAssertion(() => {
          expect(findSerializedMarkdown().value).toContain(references[trigger]);
        });
      });
    });
  });

  describe('when a wiki page is linked', () => {
    beforeEach(async () => {
      typeInContentEditor('[[My');
      await waitForSuggestion('My Cool Wiki Page');
      pressKey('Enter');
      await waitForElementToBeNull(findSuggestionsDropdown);
    });

    it('requests pages from the wikis source', () => {
      expectLastRequestTo('autocompleteWikis', 'wikis');
    });

    it('inserts the page title', () => {
      expect(getText(findContentEditor())).toContain('My Cool Wiki Page');
    });

    describe('when switching to plain text', () => {
      beforeEach(async () => {
        await switchToPlainText();
      });

      it('serializes a wiki link', () => {
        expect(findMarkdownTextarea().value).toContain('[[My Cool Wiki Page|My-Cool-Wiki-Page]]');
      });
    });
  });
};
