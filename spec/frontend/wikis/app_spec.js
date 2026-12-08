import { GlAlert, GlAvatar, GlLink, GlSprintf } from '@gitlab/ui';
import { nextTick } from 'vue';
import { createWrapper as createRootWrapper } from '@vue/test-utils';
import WikiApp from '~/wikis/app.vue';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import DetailLayoutSidebarSkeleton from '~/vue_shared/components/detail_layout_sidebar_skeleton.vue';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import TimeAgo from '~/vue_shared/components/time_ago_tooltip.vue';
import WikiAlert from '~/wikis/components/wiki_alert.vue';
import TableOfContents from '~/wikis/components/table_of_contents.vue';
import WikiHeader from '~/wikis/components/wiki_header.vue';
import WikiContent from '~/wikis/components/wiki_content.vue';
import WikiForm from '~/wikis/components/wiki_form.vue';
import WikiNotesApp from '~/wikis/wiki_notes/components/wiki_notes_app.vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent, RENDER_ALL_SLOTS_TEMPLATE } from 'helpers/stub_component';
import setWindowLocation from 'helpers/set_window_location_helper';
import { PanelBreakpointInstance } from '~/panel_breakpoint_instance';
import ZenMode from '~/zen_mode';

jest.mock('~/panel_breakpoint_instance');
jest.mock('~/zen_mode');

describe('WikiApp', () => {
  let wrapper;

  const createComponent = (provide = {}) => {
    wrapper = shallowMountExtended(WikiApp, {
      provide: {
        pageHeading: 'Wiki page heading',
        wikiUrl: 'foo/bar',
        historyUrl: 'foo/history',
        ...provide,
      },
      stubs: {
        DetailLayout: stubComponent(DetailLayout, { template: RENDER_ALL_SLOTS_TEMPLATE }),
        GlSprintf,
        TimeAgo,
      },
    });
  };

  const findDetailLayout = () => wrapper.findComponent(DetailLayout);
  const findLastVersion = () => wrapper.findByTestId('wiki-page-last-version');

  describe('full screen mode', () => {
    beforeEach(() => {
      createComponent();
    });

    it('sets up full screen mode once', () => {
      expect(ZenMode).toHaveBeenCalledTimes(1);
    });

    it('tears down full screen mode when destroyed', () => {
      const [zenMode] = ZenMode.mock.instances;

      wrapper.destroy();

      expect(zenMode.destroy).toHaveBeenCalled();
    });
  });

  const expectEditingInterface = () => {
    it('does not show the wiki content', () => {
      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
    });

    it('does show the wiki edit form', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);
    });

    it('does not show the wiki header', () => {
      expect(wrapper.findComponent(WikiHeader).exists()).toBe(false);
    });

    it('hides the page heading and content inset for the edit form', () => {
      expect(findDetailLayout().props('hidePageHeading')).toBe(true);
      expect(findDetailLayout().classes()).not.toContain('gl-px-5');
    });

    it('limits the editor width like the page', () => {
      expect(findDetailLayout().classes()).toEqual(
        expect.arrayContaining(['container-limited', 'gl-mx-auto']),
      );
    });
  };

  describe('with default settings', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders without error', () => {
      expect(wrapper.exists()).toBe(true);
    });

    it('does not show any alert', () => {
      expect(wrapper.findComponent(GlAlert).exists()).toBe(false);
      expect(wrapper.findComponent(WikiAlert).exists()).toBe(false);
    });

    it('renders the page heading in the detail layout', () => {
      expect(findDetailLayout().props()).toMatchObject({
        heading: 'Wiki page heading',
        hidePageHeading: false,
      });
      expect(wrapper.findByTestId('slot-heading').text()).toBe('Wiki page heading');
      expect(wrapper.findByTestId('slot-heading').find('span').classes()).toContain(
        'gl-wrap-anywhere',
      );
      expect(findDetailLayout().classes()).toContain('gl-px-5');
    });

    it('limits the page width like other detail pages', () => {
      expect(findDetailLayout().classes()).toEqual(
        expect.arrayContaining(['container-limited', 'gl-mx-auto']),
      );
    });

    it('does show the wiki header', () => {
      expect(wrapper.findComponent(WikiHeader).exists()).toBe(true);
    });

    it('does show the wiki content', () => {
      expect(wrapper.findComponent(WikiContent).exists()).toBe(true);
    });

    it('does not show the wiki edit form', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(false);
    });

    it('does show the wiki notes in the activity slot, inset by the layout', () => {
      const notes = wrapper.findByTestId('slot-activity').findComponent(WikiNotesApp);

      expect(notes.exists()).toBe(true);
      expect(notes.classes()).not.toContain('gl-px-5');
    });

    it('does not render the alerts slot', () => {
      expect(wrapper.findByTestId('slot-alerts').exists()).toBe(false);
    });

    it('toggles editing state', async () => {
      expect(wrapper.findComponent(WikiContent).exists()).toBe(true);
      expect(wrapper.findComponent(WikiForm).exists()).toBe(false);

      wrapper.getComponent(WikiHeader).vm.$emit('is-editing', true);
      await nextTick();

      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);

      wrapper.getComponent(WikiForm).vm.$emit('is-editing', false);
      await nextTick();

      expect(wrapper.findComponent(WikiContent).exists()).toBe(true);
      expect(wrapper.findComponent(WikiForm).exists()).toBe(false);
    });
  });

  describe('when creating a new page', () => {
    beforeEach(() => {
      setWindowLocation('?view=create');
      createComponent({ pagePersisted: false });
    });

    expectEditingInterface();

    it('does not show the wiki notes', () => {
      expect(wrapper.findComponent(WikiNotesApp).exists()).toBe(false);
    });
  });

  describe('when opening an edit URL on an existing page', () => {
    beforeEach(() => {
      setWindowLocation('?edit=true');
      createComponent({ pagePersisted: true });
    });

    expectEditingInterface();

    it('does show the wiki notes with their own inset', () => {
      expect(wrapper.findComponent(WikiNotesApp).classes()).toContain('gl-px-5');
    });
  });

  describe('when editing the custom sidebar', () => {
    beforeEach(() => {
      setWindowLocation('?edit=true');
      createComponent({ pagePersisted: true, wikiUrl: '_sidebar' });
    });

    expectEditingInterface();

    it('does not show the wiki notes', () => {
      expect(wrapper.findComponent(WikiNotesApp).exists()).toBe(false);
    });
  });

  describe('when editing a saved wiki page', () => {
    beforeEach(() => {
      setWindowLocation('?edit=true');
      createComponent({ pagePersisted: true });
    });

    it('does show the wiki notes', () => {
      expect(wrapper.findComponent(WikiNotesApp).exists()).toBe(true);
    });
  });

  describe('table of contents', () => {
    const headings = [
      { text: 'First', href: '#first', subHeadings: [] },
      { text: 'Second', href: '#second', subHeadings: [] },
    ];
    const findTableOfContents = () =>
      wrapper.findByTestId('slot-sidebar').findComponent(TableOfContents);
    const findSidebarSkeleton = () =>
      wrapper.findByTestId('slot-sidebar').findComponent(DetailLayoutSidebarSkeleton);

    beforeEach(() => {
      PanelBreakpointInstance.isBreakpointUp.mockReturnValue(true);
      createComponent();
    });

    it('does not render the sidebar before the content reports headings', () => {
      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
      expect(findDetailLayout().classes()).not.toContain('wiki-page-has-toc');
    });

    describe('while the content is loading', () => {
      beforeEach(async () => {
        wrapper.getComponent(WikiContent).vm.$emit('loading', true);
        await nextTick();
      });

      it('renders the sidebar skeleton', () => {
        expect(findSidebarSkeleton().exists()).toBe(true);
        expect(findTableOfContents().exists()).toBe(false);
      });

      it('keeps the skeleton sidebar out of the tab order', () => {
        expect(findDetailLayout().props('sidebarLoading')).toBe(true);
      });

      it('removes the breakpoint listener when destroyed', () => {
        const [onBreakpointChange] =
          PanelBreakpointInstance.addBreakpointListener.mock.calls.at(-1);

        wrapper.destroy();

        expect(PanelBreakpointInstance.removeBreakpointListener).toHaveBeenCalledWith(
          onBreakpointChange,
        );
      });

      describe('when the panel narrows below the medium breakpoint', () => {
        beforeEach(async () => {
          const [onBreakpointChange] =
            PanelBreakpointInstance.addBreakpointListener.mock.calls.at(-1);

          PanelBreakpointInstance.isBreakpointUp.mockReturnValue(false);
          onBreakpointChange();
          await nextTick();
        });

        it('removes the sidebar', () => {
          expect(PanelBreakpointInstance.isBreakpointUp).toHaveBeenLastCalledWith('md');
          expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
        });
      });

      describe('once the content loads with headings', () => {
        beforeEach(async () => {
          wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
          wrapper.getComponent(WikiContent).vm.$emit('loading', false);
          await nextTick();
        });

        it('replaces the skeleton with the headings', () => {
          expect(findSidebarSkeleton().exists()).toBe(false);
          expect(findTableOfContents().props('headings')).toEqual(headings);
        });

        it('puts the sidebar back in the tab order', () => {
          expect(findDetailLayout().props('sidebarLoading')).toBe(false);
        });
      });

      describe('once the content loads without headings', () => {
        beforeEach(async () => {
          wrapper.getComponent(WikiContent).vm.$emit('headings', []);
          wrapper.getComponent(WikiContent).vm.$emit('loading', false);
          await nextTick();
        });

        it('removes the sidebar', () => {
          expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
        });
      });

      describe('when switching to editing', () => {
        beforeEach(async () => {
          wrapper.getComponent(WikiHeader).vm.$emit('is-editing', true);
          await nextTick();
        });

        it('removes the sidebar', () => {
          expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
        });
      });
    });

    it('renders the headings from the content in the layout sidebar', async () => {
      wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
      await nextTick();

      expect(findTableOfContents().props('headings')).toEqual(headings);
      expect(findDetailLayout().classes()).toContain('wiki-page-has-toc');
      expect(findDetailLayout().props()).toMatchObject({
        sidebarLabel: 'On this page',
        sidebarFirst: true,
        sidebarToggle: true,
        keepSidebarWhenStacked: true,
        showSidebar: true,
      });
    });

    it('does not render the sidebar when the content has no headings', async () => {
      wrapper.getComponent(WikiContent).vm.$emit('headings', []);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
    });

    it('does not render the sidebar when the content has a single heading', async () => {
      wrapper.getComponent(WikiContent).vm.$emit('headings', [headings[0]]);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
    });

    it('does not count placeholders for skipped heading levels', async () => {
      wrapper
        .getComponent(WikiContent)
        .vm.$emit('headings', [{ text: '', href: '#', subHeadings: [headings[0]] }]);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
    });

    it('counts sub-headings', async () => {
      const nestedHeadings = [{ ...headings[0], subHeadings: [headings[1]] }];

      wrapper.getComponent(WikiContent).vm.$emit('headings', nestedHeadings);
      await nextTick();

      expect(findTableOfContents().props('headings')).toEqual(nestedHeadings);
    });

    describe('sidebar toggle', () => {
      const findLocalStorageSync = () => wrapper.findComponent(LocalStorageSync);

      beforeEach(async () => {
        wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
        await nextTick();
      });

      it('syncs the visibility with local storage', () => {
        expect(findLocalStorageSync().props()).toMatchObject({
          storageKey: 'wiki_show_table_of_contents',
          value: true,
        });
      });

      it('hides the table of contents when toggled', async () => {
        findDetailLayout().vm.$emit('toggle-sidebar', false);
        await nextTick();

        expect(findDetailLayout().props('showSidebar')).toBe(false);
        expect(findDetailLayout().classes()).not.toContain('wiki-page-has-toc');
        expect(findLocalStorageSync().props('value')).toBe(false);
      });

      it('restores the visibility from local storage', async () => {
        findLocalStorageSync().vm.$emit('input', false);
        await nextTick();

        expect(findDetailLayout().props('showSidebar')).toBe(false);
      });
    });

    it('hides the sidebar while editing', async () => {
      wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
      await nextTick();
      wrapper.getComponent(WikiHeader).vm.$emit('is-editing', true);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
    });

    it('waits for the reloaded content to report headings after editing', async () => {
      wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
      await nextTick();
      wrapper.getComponent(WikiHeader).vm.$emit('is-editing', true);
      await nextTick();
      wrapper.getComponent(WikiForm).vm.$emit('is-editing', false);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);

      wrapper.getComponent(WikiContent).vm.$emit('headings', headings);
      await nextTick();

      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(true);
    });
  });

  describe('with the fluid layout', () => {
    it('does not limit the page width', () => {
      createComponent({ fluidLayout: true });

      expect(findDetailLayout().classes()).not.toContain('container-limited');
    });

    it('does not limit the editor width', async () => {
      setWindowLocation('?edit=true');
      createComponent({ fluidLayout: true, pagePersisted: true });
      await nextTick();

      expect(findDetailLayout().classes()).not.toContain('container-limited');
    });

    it('keeps the layout-fluid class around the editor', async () => {
      setWindowLocation('?edit=true');
      createComponent({ fluidLayout: true, pagePersisted: true });
      await nextTick();

      expect(findDetailLayout().classes()).toContain('layout-fluid');
    });
  });

  describe('last version information', () => {
    const lastVersionProvide = {
      lastVersion: '2024-06-03T01:53:28.000Z',
      pageVersion: { author_name: 'Test author', authored_date: '2024-06-03T01:53:28.000Z' },
      authorUrl: 'http://author.url',
      authorAvatarUrl: 'http://author.url/avatar.png',
      authorId: '42',
    };

    it('renders it as the page description', () => {
      createComponent(lastVersionProvide);

      expect(wrapper.findByTestId('slot-description').text()).toBe(
        'Last edited by Test author Jun 3, 2024',
      );
    });

    it('renders the author avatar before the author name', () => {
      createComponent(lastVersionProvide);

      expect(findLastVersion().findComponent(GlAvatar).props()).toMatchObject({
        src: 'http://author.url/avatar.png',
        entityName: 'Test author',
        size: 16,
      });
    });

    it('links the author name to the user popover', () => {
      createComponent(lastVersionProvide);

      const link = findLastVersion().findComponent(GlLink);

      expect(link.classes()).toContain('js-user-link');
      expect(link.attributes('data-user-id')).toBe('42');
      expect(link.attributes('data-placement')).toBe('bottom');
    });

    it('does not set a user ID for authors without a GitLab account', () => {
      createComponent({ ...lastVersionProvide, authorId: null });

      expect(findLastVersion().findComponent(GlLink).attributes('data-user-id')).toBeUndefined();
    });

    it('does not render it without a last version', () => {
      createComponent();

      expect(findLastVersion().exists()).toBe(false);
    });

    it('does not render it while editing', async () => {
      setWindowLocation('?edit=true');
      createComponent({ ...lastVersionProvide, pagePersisted: true });
      await nextTick();

      expect(findLastVersion().exists()).toBe(false);
    });
  });

  describe('when viewing a historical page', () => {
    beforeEach(() => {
      createComponent({ isPageHistorical: true });
    });

    it('does show a notification', () => {
      const alert = wrapper.findByTestId('slot-alerts').getComponent(GlAlert);
      expect(alert.text()).toContain('This is an old version of this page.');
      expect(alert.props('primaryButtonText')).toBe('Go to most recent version');
      expect(alert.props('primaryButtonLink')).toBe('foo/bar');
      expect(alert.props('secondaryButtonText')).toBe('Browse history');
      expect(alert.props('secondaryButtonLink')).toBe('foo/history');
    });
  });

  describe('when the page has an error', () => {
    beforeEach(() => {
      createComponent({
        error: 'Some Error',
      });
    });

    it('does show a notification', () => {
      const alert = wrapper.findByTestId('slot-alerts').getComponent(WikiAlert);
      expect(alert.props('error')).toBe('Some Error');
    });

    it('enters edit mode', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);
      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
    });

    it('does not show the wiki header', () => {
      expect(wrapper.findComponent(WikiHeader).exists()).toBe(false);
    });
  });

  describe('when the page has an error on a new page', () => {
    beforeEach(() => {
      createComponent({
        error: 'Validation failed',
        pagePersisted: false,
      });
    });

    it('enters edit mode', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);
      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
    });

    it('does show the error notification', () => {
      const alert = wrapper.getComponent(WikiAlert);
      expect(alert.props('error')).toBe('Validation failed');
    });

    it('does not show the wiki notes', () => {
      expect(wrapper.findComponent(WikiNotesApp).exists()).toBe(false);
    });
  });

  describe('when the page has an error on an existing page', () => {
    beforeEach(() => {
      createComponent({
        error: 'Validation failed',
        pagePersisted: true,
      });
    });

    it('enters edit mode', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);
      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
    });

    it('does show the wiki notes', () => {
      expect(wrapper.findComponent(WikiNotesApp).exists()).toBe(true);
    });
  });

  describe('when the last save failed because someone else edited the page', () => {
    beforeEach(() => {
      setWindowLocation('?edit=true');
      createComponent({ pagePersisted: true, pageChanged: true });
    });

    it('tells the edit form', () => {
      expect(wrapper.getComponent(WikiForm).props('pageChanged')).toBe(true);
    });

    it('does not tell a form opened after leaving edit mode', async () => {
      wrapper.getComponent(WikiForm).vm.$emit('is-editing', false);
      await nextTick();
      wrapper.getComponent(WikiHeader).vm.$emit('is-editing', true);
      await nextTick();

      expect(wrapper.getComponent(WikiForm).props('pageChanged')).toBe(false);
    });
  });

  describe('saved drafts', () => {
    const pageInfo = {
      persisted: true,
      title: 'My page',
      content: 'My page content',
      format: 'markdown',
      path: '/wikis/my-page',
      createPath: '/wikis/new',
    };

    const seedDraft = (path, { title = 'My page', content = 'My page content' } = {}) => {
      localStorage.setItem(`autosave/${path}/title`, title);
      localStorage.setItem(`autosave/${path}/content`, content);
      localStorage.setItem(`autosave/${path}/commit`, 'Update My page');
      localStorage.setItem(`autosave/${path}/collaboration`, 'retained session proof');
      localStorage.setItem(`autosave/${path}/collaboration/lockVersion`, 'saved-version');
    };

    const draftExists = (path) => localStorage.getItem(`autosave/${path}/content`) !== null;

    afterEach(() => {
      localStorage.clear();
    });

    describe.each`
      scenario               | path
      ${'the page'}          | ${'/wikis/my-page'}
      ${'a new page create'} | ${'/wikis/new'}
    `('when a draft for $scenario matches the shown page', ({ path }) => {
      beforeEach(() => {
        seedDraft(path, { content: 'My page content\n' });
        createComponent({ pageInfo });
      });

      it('clears the draft', () => {
        expect(draftExists(path)).toBe(false);
        expect(localStorage.getItem(`autosave/${path}/commit`)).toBeNull();
        expect(localStorage.getItem(`autosave/${path}/collaboration`)).toBeNull();
        expect(localStorage.getItem(`autosave/${path}/collaboration/lockVersion`)).toBeNull();
      });
    });

    describe('when the page was saved with CRLF line endings', () => {
      const crlfPageInfo = { ...pageInfo, content: 'First line\r\n\r\nSecond line\r\n' };

      it('clears a matching LF draft', () => {
        seedDraft('/wikis/my-page', { content: 'First line\n\nSecond line\n' });
        createComponent({ pageInfo: crlfPageInfo });

        expect(draftExists('/wikis/my-page')).toBe(false);
      });

      it('keeps a different LF draft', () => {
        seedDraft('/wikis/my-page', { content: 'First line\n\nChanged second line\n' });
        createComponent({ pageInfo: crlfPageInfo });

        expect(draftExists('/wikis/my-page')).toBe(true);
      });
    });

    describe('when the draft differs from the shown page', () => {
      beforeEach(() => {
        seedDraft('/wikis/my-page', { content: 'unsaved changes' });
        createComponent({ pageInfo });
      });

      it('keeps the draft', () => {
        expect(draftExists('/wikis/my-page')).toBe(true);
        expect(localStorage.getItem('autosave//wikis/my-page/collaboration')).toBe(
          'retained session proof',
        );
      });
    });

    describe('when the edit form is shown', () => {
      beforeEach(() => {
        seedDraft('/wikis/my-page');
        setWindowLocation('?edit=true');
        createComponent({ pageInfo, pagePersisted: true });
      });

      it('keeps the draft', () => {
        expect(draftExists('/wikis/my-page')).toBe(true);
      });
    });
  });

  describe('when URL has view=create param', () => {
    beforeEach(() => {
      setWindowLocation('?view=create');
      createComponent();
    });

    it('enters edit mode', () => {
      expect(wrapper.findComponent(WikiForm).exists()).toBe(true);
      expect(wrapper.findComponent(WikiContent).exists()).toBe(false);
    });
  });

  describe('when exiting edit mode', () => {
    let pushStateSpy;

    beforeEach(async () => {
      setWindowLocation('?edit=true&view=create');
      pushStateSpy = jest.spyOn(window.history, 'pushState').mockImplementation(() => {});
      createComponent();
      await nextTick();

      wrapper.getComponent(WikiForm).vm.$emit('is-editing', false);
      await nextTick();
    });

    afterEach(() => {
      pushStateSpy.mockRestore();
    });

    it('removes both edit and view params from URL', () => {
      expect(pushStateSpy).toHaveBeenCalled();
      const pushedUrl = pushStateSpy.mock.calls[0][2];
      expect(pushedUrl).not.toContain('edit=');
      expect(pushedUrl).not.toContain('view=');
    });
  });

  describe('when URL has open_clone_modal param', () => {
    let replaceStateSpy;

    beforeEach(() => {
      setWindowLocation('?open_clone_modal=true');
      replaceStateSpy = jest.spyOn(window.history, 'replaceState').mockImplementation(() => {});
      createComponent();
    });

    afterEach(() => {
      replaceStateSpy.mockRestore();
    });

    it('removes the open_clone_modal param from the URL', () => {
      expect(replaceStateSpy).toHaveBeenCalled();
      const replacedUrl = replaceStateSpy.mock.calls[0][2].toString();
      expect(replacedUrl).not.toContain('open_clone_modal');
    });

    it('emits BV_SHOW_MODAL to open the clone modal', () => {
      const emitted = createRootWrapper(wrapper.vm.$root).emitted('bv::show::modal');
      expect(emitted).toHaveLength(1);
      expect(emitted[0]).toContain('clone-wiki-modal');
    });
  });

  describe('below the medium breakpoint while the content is loading', () => {
    beforeEach(async () => {
      PanelBreakpointInstance.isBreakpointUp.mockReturnValue(false);
      createComponent();
      wrapper.getComponent(WikiContent).vm.$emit('loading', true);
      await nextTick();
    });

    it('does not render the sidebar', () => {
      expect(wrapper.findByTestId('slot-sidebar').exists()).toBe(false);
    });
  });
});
