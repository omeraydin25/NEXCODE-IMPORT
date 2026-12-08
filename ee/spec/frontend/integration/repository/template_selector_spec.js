import licensePage from 'test_fixtures/repository/integration/edit_blob_license.html';
import readmePage from 'test_fixtures/repository/integration/edit_blob_readme.html';
import FilepathForm from '~/blob/filepath_form/components/filepath_form.vue';
import {
  fullMount,
  screen,
  waitAndClick,
  waitForElement,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';

const findTemplateSelector = () => screen.queryByTestId('template-selector');
const findTab = (href) => document.querySelector(`.file-editor .nav-links a[href="${href}"]`);

// The form listens for clicks on the page's server-rendered tabs, so mount it beside them.
const mountEditor = (pageHtml) => {
  const page = new DOMParser().parseFromString(pageHtml, 'text/html');
  const { inputOptions, templates, selected } = page.querySelector(
    '#js-template-selectors-menu',
  ).dataset;
  const fileEditor = document.createElement('div');
  fileEditor.className = 'file-editor';
  fileEditor.appendChild(page.querySelector('.file-editor .nav-links'));
  document.body.appendChild(fileEditor);

  // Mirrors getInputOptions in app/assets/javascripts/blob/filepath_form/index.js
  const { testid, qa_selector: qaSelector, ...options } = JSON.parse(inputOptions);

  fullMount(FilepathForm, {
    propsData: {
      inputOptions: { ...options, 'data-testid': testid },
      templates: JSON.parse(templates),
      initialTemplate: selected,
    },
  });
};

describe('Template selector menu', () => {
  afterEach(() => {
    document.querySelector('.file-editor')?.remove();
  });

  describe('when editing a file that matches a template type', () => {
    setupBeforeEach(async () => {
      mountEditor(licensePage);
      await waitForElement(findTemplateSelector);
    });

    it('hides the menu on Preview and shows it again on Write', async () => {
      await waitAndClick(() => findTab('#preview'));
      await waitForElementToBeNull(findTemplateSelector);

      await waitAndClick(() => findTab('#editor'));
      await waitForElement(findTemplateSelector);
    });
  });

  describe('when editing a file that matches no template type', () => {
    setupBeforeEach(async () => {
      mountEditor(readmePage);
      await waitForElement(() => screen.queryByLabelText('File path'));
    });

    it('does not show the menu on Write or Preview', async () => {
      expect(findTemplateSelector()).toBe(null);

      await waitAndClick(() => findTab('#preview'));
      expect(findTemplateSelector()).toBe(null);

      await waitAndClick(() => findTab('#editor'));
      expect(findTemplateSelector()).toBe(null);
    });
  });
});
