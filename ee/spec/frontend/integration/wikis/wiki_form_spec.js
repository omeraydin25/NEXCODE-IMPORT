import { http, HttpResponse } from 'msw';
import { setupBeforeEach } from '@gitlab/frontend-tests/integration/setup-budget';
import emojis from 'public/-/emojis/4/emojis.json';
import { initEmojiMock, clearEmojiMock } from 'helpers/emoji';
import projectWikiNewPage from 'test_fixtures/wikis/integration/project_wiki_new_page.html';
import groupWikiNewPage from 'test_fixtures/wikis/integration/group_wiki_new_page.html';
import projectWikiPage from 'test_fixtures/wikis/integration/project_wiki_page.html';
import groupWikiPage from 'test_fixtures/wikis/integration/group_wiki_page.html';
import projectWikiAttachmentUpload from 'test_fixtures/wikis/integration/project_wiki_attachment_upload.json';
import groupWikiAttachmentUpload from 'test_fixtures/wikis/integration/group_wiki_attachment_upload.json';
import projectWikiAutocompleteSources from 'test_fixtures/rich_text_editor/integration/project_wiki_autocomplete_sources.json';
import groupWikiAutocompleteSources from 'test_fixtures/rich_text_editor/integration/group_wiki_autocomplete_sources.json';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  getText,
  recordedDataset,
  screen,
  setInputValue,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { autocompleteSourceVariants } from 'ee_jest/integration/rich_text_editor/rest_endpoints';
import { stubUnsupportedExecCommand } from 'ee_jest/integration/rich_text_editor/test_setup';
import { server } from 'ee_jest/integration/server';
import { installWikiFormHandlers } from './form_handlers';
import { GROUP_WIKI_ATTACHMENTS_PATH, PROJECT_WIKI_ATTACHMENTS_PATH } from './handlers';
import {
  WIKI_APP_SELECTOR,
  failDataImageLoads,
  mountWikiEditPage,
  reloadWikiEditPage,
} from './test_setup';

const findForm = () => document.querySelector('.wiki-form');
const findTitleInput = () => screen.queryByTestId('wiki-title-textbox');
const findContentInput = () => screen.queryByTestId('markdown-editor-form-field');
const findSubmitButton = () => screen.queryByTestId('wiki-submit-button');
const findCancelButton = () => screen.queryByTestId('wiki-cancel-button');
const findPageContent = () => screen.queryByTestId('wiki-page-content');
const findCommitMessageInput = () => screen.queryByTestId('wiki-message-textbox');
const findHiddenCommitMessage = () => findForm()?.querySelector('input[name="wiki[message]"]');
const findHiddenContent = () => findForm()?.querySelector('input[name="wiki[content]"]');
const findPageOptionsToggle = () => document.getElementById('wiki-page-options');
const findFormatSelect = () => document.getElementById('wiki_format');
const findTemplateItems = () => screen.queryAllByTestId(/^listbox-item-.*\/raw$/);
const findTemplateItem = (title) =>
  findTemplateItems().find((item) => getText(item) === title) ?? null;
const findAttachButton = () => screen.queryByTestId('button-attach-file');
const findUploadingProgress = () => findForm()?.querySelector('.uploading-progress-container');
const findAttachingMessage = () => findForm()?.querySelector('.attaching-file-message');
const findCancelUploadButton = () => findForm()?.querySelector('.button-cancel-uploading-files');
const findAttachedFilePaths = () =>
  [...(findForm()?.querySelectorAll('input[name="files[]"]') ?? [])].map(({ value }) => value);
const findAutocompleteView = (id) => {
  const view = document.getElementById(id);
  return view && view.style.display !== 'none' ? view : null;
};

const openPageOptions = () => waitAndClick(findPageOptionsToggle);

const openTemplates = async () => {
  await openPageOptions();
  const panel = findPageOptionsToggle().closest('.gl-new-dropdown');
  await waitAndClick(() => within(panel).queryByRole('button', { name: /Choose a template/ }));
};

const typeInContent = (text) => {
  const textarea = findContentInput();
  textarea.focus();
  setInputValue(textarea, text);
  textarea.setSelectionRange(text.length, text.length);
  textarea.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));
};

const dkPng = () => new File([''], 'dk.png', { type: 'image/png' });

const dropFile = (file) => {
  const event = new Event('drop', { bubbles: true, cancelable: true });
  event.dataTransfer = { files: [file], types: ['Files'] };
  findForm().querySelector('.div-dropzone').dispatchEvent(event);
};

// Holds the upload's response body open, so the upload stays in progress until `release` is called.
const holdUploads = ({ path, upload }) => {
  let release;
  const body = new ReadableStream({
    start(controller) {
      release = () => {
        controller.enqueue(new TextEncoder().encode(JSON.stringify(upload)));
        controller.close();
      };
    },
  });

  server.use(
    http.post(
      path,
      () => new HttpResponse(body, { headers: { 'Content-Type': 'application/json' } }),
    ),
  );

  return () => release();
};

describe.each`
  host         | page                  | autocompleteSources               | responses  | longNameMembers    | attachments
  ${'project'} | ${projectWikiNewPage} | ${projectWikiAutocompleteSources} | ${'base'}  | ${'longName'}      | ${{ path: PROJECT_WIKI_ATTACHMENTS_PATH, upload: projectWikiAttachmentUpload }}
  ${'group'}   | ${groupWikiNewPage}   | ${groupWikiAutocompleteSources}   | ${'group'} | ${'groupLongName'} | ${{ path: GROUP_WIKI_ATTACHMENTS_PATH, upload: groupWikiAttachmentUpload }}
`(
  'Wiki form on a new $host wiki page',
  ({ page, autocompleteSources, responses, longNameMembers, attachments }) => {
    const newPageOptions = { page, autocompleteSources };
    const formatOptions = JSON.parse(recordedDataset(page, WIKI_APP_SELECTOR).formatOptions);

    stubUnsupportedExecCommand();

    setupBeforeEach(async () => {
      installWikiFormHandlers();
      await initEmojiMock(emojis);
      Object.values(autocompleteSourceVariants).forEach((variants) =>
        setQueryVariant(variants)[responses](),
      );
      mountWikiEditPage(newPageOptions);
      await waitForElement(findSubmitButton);
    });

    afterEach(() => {
      clearEmojiMock();
    });

    it('shows all available formats in the dropdown', async () => {
      await openPageOptions();

      const options = [...findFormatSelect().options].map((option) => [
        getText(option),
        option.value,
      ]);

      expect(options).toEqual(Object.entries(formatOptions));
    });

    describe('when the content is cleared', () => {
      beforeEach(async () => {
        setInputValue(findContentInput(), 'Some content');
        await waitForAssertion(() => {
          expect(findHiddenContent().value).toBe('Some content');
        });
        setInputValue(findContentInput(), '');
        await waitForAssertion(() => {
          expect(findHiddenContent().value).toBe('');
        });
      });

      it('does not disable the submit button', () => {
        expect(findSubmitButton().getAttribute('aria-disabled')).not.toBe('true');
      });
    });

    describe('when the user reloads the page after typing', () => {
      beforeEach(async () => {
        setInputValue(findTitleInput(), 'Test title');
        setInputValue(findContentInput(), 'This is a test');
        findSubmitButton().click();
        setInputValue(await waitForElement(findCommitMessageInput), 'Test commit message');
        await waitForAssertion(() => {
          expect(findHiddenCommitMessage().value).toBe('Test commit message');
        });

        reloadWikiEditPage(newPageOptions);
        await waitForElement(findSubmitButton);
      });

      it('keeps the title and content', () => {
        expect(findTitleInput().value).toBe('Test title');
        expect(findContentInput().value).toBe('This is a test');
      });

      it('keeps the commit message', async () => {
        findSubmitButton().click();

        expect((await waitForElement(findCommitMessageInput)).value).toBe('Test commit message');
      });
    });

    describe('attachments', () => {
      failDataImageLoads();

      it('shows "Attach a file or image" button before uploading', () => {
        expect(findAttachButton()).not.toBeNull();
        expect(findUploadingProgress().classList).toContain('hide');
      });

      describe('when uploading is in progress', () => {
        let releaseUpload;

        beforeEach(async () => {
          releaseUpload = holdUploads(attachments);
          dropFile(dkPng());
          await waitForAssertion(() => {
            expect(findUploadingProgress().classList).not.toContain('hide');
          });
        });

        afterEach(() => {
          releaseUpload();
        });

        it('shows "Attaching a file" message on uploading 1 file', async () => {
          await waitForAssertion(() => {
            expect(getText(findAttachingMessage())).toBe('Attaching a file -');
          });
          expect(findUploadingProgress().classList).not.toContain('hide');
        });

        it('cancels uploading on clicking to "Cancel" button', async () => {
          findCancelUploadButton().click();

          await waitForAssertion(() => {
            expect(findCancelUploadButton().classList).toContain('hide');
            expect(findUploadingProgress().classList).toContain('hide');
          });
        });
      });

      describe('when uploading is complete', () => {
        beforeEach(async () => {
          setInputValue(findContentInput(), '');
          dropFile(dkPng());
          await waitForAssertion(() => {
            expect(findAttachedFilePaths()).toHaveLength(1);
            expect(findContentInput().value).not.toBe('');
          });
        });

        it('shows "Attach a file or image" button on uploading complete', () => {
          expect(findAttachButton()).not.toBeNull();
          expect(findUploadingProgress().classList).toContain('hide');
        });

        it('adds the markdown link to the page', () => {
          expect(findContentInput().value).toMatch(/!\[dk\]\(uploads\/[0-9a-f]{32}\/dk\.png\)/);
        });
      });
    });

    describe('autocomplete', () => {
      it.each`
        text       | view                       | suggestion
        ${'#'}     | ${'at-view-issues'}        | ${'My Cool Linked Issue'}
        ${'~'}     | ${'at-view-labels'}        | ${'My Cool Label'}
        ${'!'}     | ${'at-view-mergerequests'} | ${'My Cool Merge Request'}
        ${'%'}     | ${'at-view-milestones'}    | ${'My Cool Milestone'}
        ${'@'}     | ${'at-view-users'}         | ${'abc123'}
        ${':smil'} | ${'at-view-58'}            | ${'smile_cat'}
        ${'[[My'}  | ${'at-view-wikis'}         | ${'My Cool Wiki Page'}
      `('suggests $suggestion for $text', async ({ text, view, suggestion }) => {
        typeInContent(text);

        await waitForAssertion(() => {
          expect(getText(findAutocompleteView(view))).toContain(suggestion);
        });
      });

      it('shows the emoji autocompletion dropdown', async () => {
        typeInContent(':');

        await waitForAssertion(() => {
          expect(getText(findAutocompleteView('at-view-58'))).toContain('grinning');
        });
      });

      it('autocompletes items with long names', async () => {
        setQueryVariant(autocompleteSourceVariants.members)[longNameMembers]();
        typeInContent('@ReallyLongUsername1234567');

        await waitForAssertion(() => {
          expect(getText(findAutocompleteView('at-view-users'))).toContain(
            'ReallyLongUsername1234567890',
          );
        });
      });
    });

    describe('templates', () => {
      it('applies the template on select', async () => {
        await openTemplates();
        findTemplateItem('Template title 1').click();

        await waitForAssertion(() => {
          expect(findContentInput().value).toBe('Template 1 content');
        });
      });

      describe('when the page already has content', () => {
        const findApplyTemplateAlert = () => {
          const markdownField = screen.queryByTestId('markdown-field');
          return markdownField ? within(markdownField).queryByRole('alert') : null;
        };

        beforeEach(async () => {
          setInputValue(findContentInput(), 'Existing content');
          await openTemplates();
          findTemplateItem('Template title 1').click();
          await waitForElement(findApplyTemplateAlert);
        });

        it('shows a warning and keeps the existing content', () => {
          expect(findContentInput().value).toBe('Existing content');
          expect(getText(findApplyTemplateAlert())).toContain(
            'Applying a template will replace the existing content. Any changes you have made will be lost.',
          );
        });

        describe('when the template is applied', () => {
          beforeEach(() => {
            within(findApplyTemplateAlert())
              .getByRole('button', { name: 'Apply template' })
              .click();
          });

          it('replaces the content', async () => {
            await waitForAssertion(() => {
              expect(findContentInput().value).toBe('Template 1 content');
            });
          });
        });
      });
    });
  },
);

describe.each`
  host         | page               | autocompleteSources
  ${'project'} | ${projectWikiPage} | ${projectWikiAutocompleteSources}
  ${'group'}   | ${groupWikiPage}   | ${groupWikiAutocompleteSources}
`('Wiki form on an existing $host wiki page', ({ page, autocompleteSources }) => {
  const pageOptions = { page, autocompleteSources };

  setupBeforeEach(async () => {
    mountWikiEditPage(pageOptions);
    await waitForElement(findSubmitButton);
  });

  it('has `Update My Cool Wiki Page` as a commit message', () => {
    expect(findHiddenCommitMessage().value).toBe('Update My Cool Wiki Page');
  });

  describe('when the title is changed', () => {
    beforeEach(() => {
      setInputValue(findTitleInput(), '& < > \\ \\ { } &');
    });

    it('updates the commit message without escaping the title', async () => {
      await waitForAssertion(() => {
        expect(findHiddenCommitMessage().value).toBe('Update & < > \\ \\ { } &');
      });
    });
  });

  describe('when the user reloads the page after typing', () => {
    beforeEach(async () => {
      setInputValue(findTitleInput(), 'Test title');
      setInputValue(findContentInput(), 'This is a test');
      findSubmitButton().click();
      setInputValue(await waitForElement(findCommitMessageInput), 'Test commit message');
      await waitForAssertion(() => {
        expect(findHiddenCommitMessage().value).toBe('Test commit message');
      });

      reloadWikiEditPage(pageOptions);
      await waitForElement(findSubmitButton);
    });

    it('keeps the title, content and commit message', () => {
      expect(findTitleInput().value).toBe('Test title');
      expect(findContentInput().value).toBe('This is a test');
      expect(findHiddenCommitMessage().value).toBe('Test commit message');
    });
  });

  describe('when editing is cancelled', () => {
    beforeEach(async () => {
      findCancelButton().click();
      await waitForElement(findPageContent);
    });

    it('shows the page instead of the form', async () => {
      await waitForAssertion(() => {
        expect(getText(findPageContent())).toBe('Example');
      });
      expect(findForm()).toBeNull();
      expect(window.location.search).toBe('');
    });
  });
});
