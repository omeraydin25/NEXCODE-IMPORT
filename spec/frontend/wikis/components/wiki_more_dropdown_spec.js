import { GlDisclosureDropdown, GlDisclosureDropdownItem } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import WikiMoreDropdown from '~/wikis/components/wiki_more_dropdown.vue';
import DeleteWikiModal from '~/wikis/components/delete_wiki_modal.vue';
import CloneWikiModal from '~/wikis/components/clone_wiki_modal.vue';
import waitForPromises from 'helpers/wait_for_promises';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import { mockLocation, restoreLocation } from '../test_utils';

jest.mock('~/lib/utils/copy_to_clipboard');

describe('wikis/components/wiki_more_dropdown', () => {
  let wrapper;
  const mockToastShow = jest.fn();

  const createComponent = (provide, props = {}, slots = {}) => {
    wrapper = shallowMountExtended(WikiMoreDropdown, {
      propsData: props,
      slots,
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      provide: {
        newUrl: 'https://new.url/path',
        historyUrl: 'https://history.url/path',
        pageHeading: 'Wiki title',
        csrfToken: '',
        wikiUrl: 'https://delete.url/path',
        wikiPath: '',
        cloneSshUrl: 'ssh://clone.url/path',
        cloneHttpUrl: 'http://clone.url/path',
        templatesUrl: 'https://templates.url/path',
        pagePersisted: true,
        pageInfo: { persisted: true, path: '/gitlab-org/gitlab/-/wikis/home' },
        canCreateNewPage: true,
        ...provide,
      },
      mocks: {
        $toast: { show: mockToastShow },
      },
      stubs: {
        GlDisclosureDropdown,
        GlDisclosureDropdownItem,
        CloneWikiModal,
        DeleteWikiModal,
      },
    });
  };

  const findMoreDropdown = () => wrapper.findByTestId('wiki-more-dropdown');
  const findMoreDropdownTooltip = () => getBinding(findMoreDropdown().element, 'gl-tooltip');
  const findNewItem = () => wrapper.findByTestId('page-new-button');
  const findHistoryItem = () => wrapper.findByTestId('page-history-button');
  const findPrintItem = () => wrapper.findByTestId('page-print-button');
  const findCopyLinkItem = () => wrapper.findByTestId('page-copy-link-button');
  const findDeleteItem = () => wrapper.findByTestId('page-delete-button');
  const findTemplatesItem = () => wrapper.findByTestId('page-templates-button');
  const findCloneRepositoryItem = () => wrapper.findByTestId('page-clone-button');

  describe('toggle', () => {
    const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);

    it('renders a small horizontal ellipsis', () => {
      createComponent();

      expect(findDropdown().props()).toMatchObject({ size: 'small', icon: 'ellipsis_h' });
    });
  });

  describe('narrow screen actions', () => {
    const findNarrowActions = () => wrapper.findByTestId('wiki-more-dropdown-narrow-actions');

    it('renders the default slot in a group hidden from md up', () => {
      createComponent({}, {}, { default: '<li>Restore this version</li>' });

      expect(findNarrowActions().text()).toBe('Restore this version');
      expect(findNarrowActions().classes()).toContain('@md/panel:gl-hidden');
    });

    it('renders no group without the default slot', () => {
      createComponent();

      expect(findNarrowActions().exists()).toBe(false);
    });
  });

  describe('new page', () => {
    it('shows label "New page"', () => {
      createComponent();

      expect(findNewItem().text()).toBe('New page');
    });

    it('renders if `canCreateNewPage` is true  and `newUrl` is set', () => {
      createComponent({ canCreateNewPage: false, newUrl: false });

      expect(findNewItem().exists()).toBe(false);

      createComponent();

      expect(findNewItem().exists()).toBe(true);
    });

    it('should have new page url with the current location as back_url', () => {
      createComponent();

      expect(findNewItem().attributes('href')).toBe(
        `https://new.url/path?back_url=${encodeURIComponent(window.location.href)}`,
      );
    });

    it('shows label "New template" on a template page', () => {
      mockLocation('http://gitlab.com/gitlab-org/gitlab/-/wikis/templates/abc');

      createComponent();

      expect(findNewItem().text()).toBe('New template');

      restoreLocation();
    });
  });

  describe('history', () => {
    it('shows label "Page history"', () => {
      createComponent();

      expect(findHistoryItem().text()).toBe('Page history');
    });

    it('shows label "Template history" when page is a template', () => {
      mockLocation('http://gitlab.com/gitlab-org/gitlab/-/wikis/templates/abc');

      createComponent();

      expect(findHistoryItem().text()).toBe('Template history');

      restoreLocation();
    });

    it('renders if `history` is set', () => {
      createComponent({ historyUrl: false });

      expect(findHistoryItem().exists()).toBe(false);

      createComponent();

      expect(findHistoryItem().exists()).toBe(true);
    });

    it('should have history page url', () => {
      createComponent();

      expect(findHistoryItem().attributes('href')).toBe('https://history.url/path');
    });
  });

  describe('copy link', () => {
    it('shows label "Copy link"', () => {
      createComponent();

      expect(findCopyLinkItem().text()).toBe('Copy link');
    });

    it('shows for users who cannot edit the wiki', () => {
      createComponent({ pagePersisted: false });

      expect(findCopyLinkItem().exists()).toBe(true);
    });

    it.each`
      description                    | provide
      ${'the page is not persisted'} | ${{ pageInfo: { persisted: false, path: '/wikis/new' } }}
      ${'there is no page info'}     | ${{ pageInfo: null }}
    `('does not show when $description', ({ provide }) => {
      createComponent(provide);

      expect(findCopyLinkItem().exists()).toBe(false);
    });

    it('copies the absolute page URL and shows a toast', async () => {
      copyToClipboard.mockResolvedValue();
      createComponent();

      findCopyLinkItem().trigger('click');
      await waitForPromises();

      expect(copyToClipboard).toHaveBeenCalledWith(
        'http://test.host/gitlab-org/gitlab/-/wikis/home',
      );
      expect(mockToastShow).toHaveBeenCalledWith('Link copied to clipboard.');
    });

    it('shows a toast when copying fails', async () => {
      copyToClipboard.mockRejectedValue(new Error('Copy failed'));
      createComponent();

      findCopyLinkItem().trigger('click');
      await waitForPromises();

      expect(mockToastShow).toHaveBeenCalledWith(
        'Could not copy the page link. Copy it from the address bar.',
      );
    });
  });

  describe('print', () => {
    beforeEach(() => {
      document.body.innerHTML = `
        <div id="content-body">
          <details><summary>Summary</summary><p>Content</p></details>
          <img src="https://example.com/image.png" loading="lazy" />
        </div>'
      `;
    });

    afterEach(() => {
      document.body.innerHTML = '';
    });

    it('renders', () => {
      createComponent();

      expect(findPrintItem().exists()).toBe(true);
    });

    it('does not render for a template page', () => {
      mockLocation('http://gitlab.com/gitlab-org/gitlab/-/wikis/templates/abc');

      createComponent();

      expect(findPrintItem().exists()).toBe(false);

      restoreLocation();
    });

    describe('on click', () => {
      beforeEach(() => {
        jest.spyOn(window, 'print').mockImplementation(() => {});

        createComponent();

        findPrintItem().trigger('click');
      });

      it('should print the content', () => {
        expect(window.print).toHaveBeenCalled();
      });

      it('sets all images to eager loading', () => {
        expect(document.querySelector('img').getAttribute('loading')).toBe('eager');
      });

      it('opens all details elements', () => {
        expect(document.querySelector('details').getAttribute('open')).toBe('');
      });
    });
  });

  describe('delete', () => {
    it('shows label "Delete page"', () => {
      createComponent();

      expect(findDeleteItem().text()).toBe('Delete page');
    });

    it('renders only if `pagePersisted` is set', () => {
      createComponent({ pagePersisted: false });

      expect(findDeleteItem().exists()).toBe(false);

      createComponent();

      expect(findDeleteItem().exists()).toBe(true);
    });
  });

  describe('templates', () => {
    it('shows label "Templates"', () => {
      createComponent();

      expect(findTemplatesItem().text()).toBe('Templates');
    });

    it('renders if `templatesUrl` is set', () => {
      createComponent({ templatesUrl: false });

      expect(findTemplatesItem().exists()).toBe(false);

      createComponent();

      expect(findTemplatesItem().exists()).toBe(true);
    });

    it('should have templates page url', () => {
      createComponent();

      expect(findTemplatesItem().attributes('href')).toBe('https://templates.url/path');
    });
  });

  describe('clone repository', () => {
    it('shows label "Clone repository"', () => {
      createComponent();

      expect(findCloneRepositoryItem().text()).toBe('Clone repository');
    });

    it('renders if `cloneSshUrl` or `cloneHttpUrl` is set', () => {
      createComponent({ cloneSshUrl: '', cloneHttpUrl: '' });

      expect(findCloneRepositoryItem().exists()).toBe(false);

      createComponent();

      expect(findCloneRepositoryItem().exists()).toBe(true);
    });
  });

  describe('More actions menu', () => {
    createComponent();

    it('renders the dropdown button', () => {
      createComponent();

      expect(findMoreDropdown().exists()).toBe(true);
    });

    it('renders tooltip', () => {
      createComponent();

      expect(findMoreDropdownTooltip().value).toBe('Wiki actions');
    });
  });
});
