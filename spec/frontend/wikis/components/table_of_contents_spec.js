import { GlButton, GlCollapse, GlNavItem } from '@gitlab/ui';
import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import TableOfContents from '~/wikis/components/table_of_contents.vue';

describe('wikis/components/table_of_contents', () => {
  let wrapper;
  let scrollContainer;

  const headings = [
    {
      text: 'First',
      href: '#first',
      subHeadings: [
        { text: 'Second', href: '#second', subHeadings: [] },
        { text: '', href: '', subHeadings: [{ text: 'Third', href: '#third', subHeadings: [] }] },
      ],
    },
  ];

  const createComponent = (props = {}) => {
    wrapper = mountExtended(TableOfContents, {
      propsData: { headings, ...props },
      attachTo: scrollContainer,
    });
  };

  const findToggle = () => wrapper.findComponent(GlButton);
  const findChevron = () => wrapper.findComponentByTestId('wiki-table-of-contents-toggle-chevron');
  const findCollapse = () => wrapper.findComponent(GlCollapse);
  const findNav = () => wrapper.find('nav');
  const findNavItems = (parent) => parent.findAllComponents(GlNavItem).wrappers;
  const linksIn = (parent) =>
    findNavItems(parent).map((item) => [item.text(), item.attributes('href')]);

  beforeEach(() => {
    setHTMLFixture(`
      <div class="js-static-panel-inner">
        <h2 id="user-content-first">First</h2>
        <h3 id="user-content-second">Second</h3>
        <h5 id="user-content-third">Third</h5>
        <aside class="js-toc-scroller" style="overflow-y: auto">
          <div class="js-toc-mount"></div>
        </aside>
      </div>
    `);
    scrollContainer = document.querySelector('.js-toc-mount');
    document.querySelector('.js-static-panel-inner').scrollTo = jest.fn();
    createComponent();
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it('renders the headings in document order, without the placeholder for a skipped level', () => {
    const expected = [
      ['First', '#first'],
      ['Second', '#second'],
      ['Third', '#third'],
    ];

    expect(linksIn(findNav())).toEqual(expected);
    expect(linksIn(findCollapse())).toEqual(expected);
  });

  it('indents sub-headings by their depth', () => {
    const [first, second, third] = findNavItems(findNav());

    expect(first.classes()).not.toContain('!gl-pl-6');
    expect(second.classes()).toContain('!gl-pl-6');
    expect(third.classes()).toContain('!gl-pl-7');
  });

  it('gives each of the six heading levels its own indent', () => {
    const nest = (level) =>
      level > 6 ? [] : [{ text: `H${level}`, href: `#h${level}`, subHeadings: nest(level + 1) }];
    wrapper.destroy();
    createComponent({ headings: nest(1) });

    expect(
      findNavItems(findNav()).map((item) => item.classes().find((c) => c.startsWith('!gl-pl-'))),
    ).toEqual([undefined, '!gl-pl-6', '!gl-pl-7', '!gl-pl-8', '!gl-pl-9', '!gl-pl-10']);
  });

  it('labels the navigation with its heading', () => {
    const title = findNav().find('h2');

    expect(findNav().attributes('aria-labelledby')).toBe(title.attributes('id'));
    expect(title.text()).toBe('On this page');
  });

  it('marks the first heading as active at the top of the page', () => {
    const [first, second] = findNavItems(findNav());

    expect(first.props('selected')).toBe(true);
    expect(first.attributes('aria-current')).toBe('location');
    expect(second.props('selected')).toBe(false);
  });

  it('scrolls the panel to a selected heading and marks it as active', async () => {
    const [, second] = findNavItems(findNav());

    await second.find('a').trigger('click');

    expect(document.querySelector('.js-static-panel-inner').scrollTo).toHaveBeenCalledWith(
      expect.objectContaining({ behavior: 'auto' }),
    );
    expect(second.props('selected')).toBe(true);
    expect(second.classes()).toContain('gl-font-bold');
    expect(window.location.hash).toBe('#second');
  });

  it('moves focus to the selected heading, so keyboard navigation continues in its section', async () => {
    const [, second] = findNavItems(findNav());
    const heading = document.getElementById('user-content-second');

    await second.find('a').trigger('click');

    expect(document.activeElement).toBe(heading);
    expect(heading.getAttribute('tabindex')).toBe('-1');
  });

  it.each(['ctrlKey', 'metaKey', 'shiftKey', 'altKey'])(
    'leaves a click with %s to the browser',
    async (modifier) => {
      const [, second] = findNavItems(findNav());
      const event = new MouseEvent('click', { bubbles: true, cancelable: true, [modifier]: true });

      second.find('a').element.dispatchEvent(event);
      await nextTick();

      expect(event.defaultPrevented).toBe(false);
      expect(document.querySelector('.js-static-panel-inner').scrollTo).not.toHaveBeenCalled();
      expect(second.props('selected')).toBe(false);
    },
  );

  it('scrolls the sidebar, not the page, to keep the active heading in view', async () => {
    const scroller = document.querySelector('.js-toc-scroller');
    const panel = document.querySelector('.js-static-panel-inner');
    // jsdom ignores scrollTop writes, so give both scrollers a writable one.
    Object.defineProperty(scroller, 'scrollTop', { value: 0, writable: true });
    Object.defineProperty(panel, 'scrollTop', { value: 0, writable: true });
    jest.spyOn(scroller, 'getBoundingClientRect').mockReturnValue({ top: 0, bottom: 100 });
    const [, , third] = findNavItems(findNav());
    jest.spyOn(third.element, 'getBoundingClientRect').mockReturnValue({ top: 150, bottom: 180 });

    await third.find('a').trigger('click');
    await nextTick();
    await nextTick();

    expect(scroller.scrollTop).toBe(80);
    expect(panel.scrollTop).toBe(0);
  });

  describe('on narrow panels', () => {
    it('shows a list icon on the toggle', () => {
      expect(findToggle().props('icon')).toBe('list-bulleted');
    });

    it('collapses the list by default', () => {
      expect(findToggle().attributes('aria-expanded')).toBe('false');
      expect(findChevron().props('name')).toBe('chevron-right');
      expect(findCollapse().props('visible')).toBe(false);
    });

    it('links the toggle to the collapsed list', () => {
      expect(findToggle().attributes('aria-controls')).toBe(findCollapse().attributes('id'));
    });

    it('expands and collapses the list with the toggle', async () => {
      findToggle().vm.$emit('click');
      await nextTick();

      expect(findToggle().attributes('aria-expanded')).toBe('true');
      expect(findChevron().props('name')).toBe('chevron-down');
      expect(findCollapse().props('visible')).toBe(true);

      findToggle().vm.$emit('click');
      await nextTick();

      expect(findCollapse().props('visible')).toBe(false);
    });
  });
});
