import { GlCollapse, GlIcon, GlNavItem } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import WikiSidebarEntry from '~/wikis/components/wiki_sidebar_entry.vue';
import { useLocalStorageSpy } from 'helpers/local_storage_helper';
import setWindowLocation from 'helpers/set_window_location_helper';

describe('wikis/components/wiki_sidebar_entry', () => {
  useLocalStorageSpy();

  let wrapper;

  function buildWrapper(props = {}, provide = {}) {
    wrapper = mountExtended(WikiSidebarEntry, {
      propsData: props,
      provide: {
        canCreate: false,
        wikiSidebarTree: { tabStopSlug: null, setActiveSlug: jest.fn() },
        ...provide,
      },
      stubs: {},
    });
  }

  afterEach(() => {
    localStorage.clear();
  });

  describe('when the page has no children', () => {
    beforeEach(() => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] } });
    });

    it('renders a link to the page', () => {
      const link = wrapper.findComponent(GlNavItem);

      expect(link.text()).toBe('Foo');
      expect(link.props('href')).toBe('/foo');
      expect(link.props('selected')).toBe(false);
    });

    it('renders the + button next to the link, not inside it', () => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] } }, { canCreate: true });
      const button = wrapper.findByTestId('wiki-list-create-child-button');

      expect(button.exists()).toBe(true);
      expect(wrapper.findComponent(GlNavItem).element.contains(button.element)).toBe(false);
    });

    it('selects the item of the current page', () => {
      setWindowLocation('/foo');
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] } });

      expect(wrapper.findComponent(GlNavItem).props('selected')).toBe(true);
    });

    it('does not render a chevron', () => {
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-collapser').exists()).toBe(false);
    });

    it('renders a document icon', () => {
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe(
        'document',
      );
    });

    it('keeps the chevron space so icons align with folders', () => {
      expect(wrapper.findByTestId('wiki-sidebar-entry-chevron-space').exists()).toBe(true);
    });

    it('renders only the page icon', () => {
      expect(wrapper.findAllComponents(GlIcon).wrappers.map((icon) => icon.props('name'))).toEqual([
        'document',
      ]);
    });

    it('does not keep the chevron space when the wiki has no folders', () => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] }, hasFolders: false });

      expect(wrapper.findByTestId('wiki-sidebar-entry-chevron-space').exists()).toBe(false);
    });

    it('renders the home page as Home with a home icon', () => {
      buildWrapper({ page: { slug: 'home', title: 'home', path: '/home', children: [] } });

      expect(wrapper.findComponent(GlNavItem).text()).toBe('Home');
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe('home');
    });

    it('keeps the front matter title of the home page', () => {
      buildWrapper({ page: { slug: 'home', title: 'Team handbook', path: '/home', children: [] } });

      expect(wrapper.findComponent(GlNavItem).text()).toBe('Team handbook');
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe('home');
    });

    it('does not rename a nested page titled home', () => {
      buildWrapper({ page: { slug: 'foo/home', title: 'home', path: '/foo/home', children: [] } });

      expect(wrapper.findComponent(GlNavItem).text()).toBe('home');
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe(
        'document',
      );
    });

    it('does not show a + button to create a new page if canCreate=false', () => {
      expect(wrapper.findByTestId('wiki-list-create-child-button').exists()).toBe(false);
    });

    it('shows a + button to create a new page if canCreate=true', () => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] } }, { canCreate: true });

      expect(wrapper.findByTestId('wiki-list-create-child-button').exists()).toBe(true);
    });

    it('passes the current location as back_url to the + button', () => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] } }, { canCreate: true });

      expect(wrapper.findByTestId('wiki-list-create-child-button').attributes('href')).toBe(
        `/foo/{new_page_title}?view=create&back_url=${encodeURIComponent(window.location.href)}`,
      );
    });

    it('highlights the searchTerm in the page title', () => {
      buildWrapper({ page: { title: 'Foo', path: '/foo', children: [] }, searchTerm: 'Fo' });

      expect(wrapper.html()).toContain('<span class="gl-bg-status-warning">Fo</span>o');
    });
  });

  describe('when the page has children', () => {
    const buildWrapperWithChildren = () => {
      buildWrapper({
        page: {
          title: 'Foo',
          path: '/foo',
          children: [
            { title: 'Bar', path: '/foo/bar', children: [] },
            { title: 'Baz', path: '/foo/baz', children: [] },
          ],
        },
      });
    };

    beforeEach(buildWrapperWithChildren);

    it('renders a link to all the pages', () => {
      const links = wrapper.findAllComponents(GlNavItem);
      const expected = [
        { text: 'Foo', href: '/foo' },
        { text: 'Bar', href: '/foo/bar' },
        { text: 'Baz', href: '/foo/baz' },
      ];

      links.wrappers.forEach((link, i) => {
        expect(link.text()).toBe(expected[i].text);
        expect(link.props('href')).toBe(expected[i].href);
      });
    });

    it('renders an expanded chevron button', () => {
      const chevron = wrapper.findComponentByTestId('wiki-sidebar-entry-collapser');

      expect(chevron.props('icon')).toBe('chevron-right');
      expect(chevron.classes()).toContain('gl-rotate-90');
      expect(chevron.attributes('aria-label')).toBe('Collapse Foo');
      expect(wrapper.findComponent(GlNavItem).attributes('aria-expanded')).toBe('true');
    });

    it('keeps the chevron and + buttons out of the tree for keyboard and screen reader users', () => {
      buildWrapper(
        {
          page: {
            title: 'Foo',
            path: '/foo',
            children: [{ title: 'Bar', path: '/foo/bar', children: [] }],
          },
        },
        { canCreate: true },
      );

      [
        wrapper.findByTestId('wiki-sidebar-entry-collapser'),
        wrapper.findAllByTestId('wiki-list-create-child-button').at(0),
      ].forEach((button) => {
        expect(button.attributes('aria-hidden')).toBe('true');
        expect(button.attributes('tabindex')).toBe('-1');
      });
    });

    it('renders an open folder icon', () => {
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe(
        'folder-open',
      );
    });

    it('collapses the children when the chevron is clicked', async () => {
      const chevron = wrapper.findComponentByTestId('wiki-sidebar-entry-collapser');

      await wrapper.findByTestId('wiki-sidebar-entry-collapser').trigger('click');

      expect(chevron.classes()).not.toContain('gl-rotate-90');
      expect(chevron.attributes('aria-label')).toBe('Expand Foo');
      expect(wrapper.findComponent(GlNavItem).attributes('aria-expanded')).toBe('false');
      expect(wrapper.findComponentByTestId('wiki-sidebar-entry-icon').props('name')).toBe('folder');
      expect(wrapper.findComponent(GlCollapse).props('visible')).toBe(false);
    });

    it('does not escape the page title in the chevron label', () => {
      buildWrapper({
        page: {
          title: "Q&A's",
          path: '/qa',
          children: [{ title: 'Bar', path: '/qa/bar', children: [] }],
        },
      });

      expect(
        wrapper.findComponentByTestId('wiki-sidebar-entry-collapser').attributes('aria-label'),
      ).toBe("Collapse Q&A's");
    });

    it('renders the chevron next to the link, not inside it', () => {
      const chevron = wrapper.findByTestId('wiki-sidebar-entry-collapser');

      expect(wrapper.findComponent(GlNavItem).element.contains(chevron.element)).toBe(false);
    });

    it('stores the value of the collapsed state in local storage', async () => {
      await wrapper.findByTestId('wiki-sidebar-entry-collapser').trigger('click');

      expect(localStorage.setItem).toHaveBeenCalledWith('wiki:/foo:collapsed', 'true');

      await wrapper.findByTestId('wiki-sidebar-entry-collapser').trigger('click');

      expect(localStorage.setItem).toHaveBeenCalledWith('wiki:/foo:collapsed', 'false');
    });
  });

  describe('when the folder has no page of its own', () => {
    const findItem = () => wrapper.findComponent(GlNavItem);

    beforeEach(() => {
      buildWrapper({
        page: {
          title: 'Foo',
          path: '/foo',
          hasPage: false,
          children: [{ title: 'Bar', path: '/foo/bar', hasPage: true, children: [] }],
        },
      });
    });

    it('renders the item as a toggle instead of a link', () => {
      expect(findItem().props('href')).toBe(null);
      expect(findItem().element.tagName).toBe('BUTTON');
      expect(findItem().attributes('aria-expanded')).toBe('true');
    });

    it('renders the chevron as an icon, not a nested button', () => {
      const chevron = wrapper.findComponentByTestId('wiki-sidebar-entry-collapser');

      expect(chevron.element.tagName).toBe('svg');
      expect(chevron.props('name')).toBe('chevron-right');
    });

    it('collapses the children when the item is clicked', async () => {
      await findItem().trigger('click');

      expect(findItem().attributes('aria-expanded')).toBe('false');
      expect(wrapper.findComponent(GlCollapse).props('visible')).toBe(false);
    });

    it('keeps the folder open when its + button is clicked', async () => {
      buildWrapper(
        {
          page: {
            title: 'Foo',
            path: '/foo',
            hasPage: false,
            children: [{ title: 'Bar', path: '/foo/bar', hasPage: true, children: [] }],
          },
        },
        { canCreate: true },
      );

      await wrapper.findByTestId('wiki-list-create-child-button').trigger('click');

      expect(findItem().attributes('aria-expanded')).toBe('true');
      expect(wrapper.findComponent(GlCollapse).props('visible')).toBe(true);
    });
  });
});
