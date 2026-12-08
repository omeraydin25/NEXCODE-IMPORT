import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { useFakeRequestAnimationFrame } from 'helpers/fake_request_animation_frame';
import { useMockResizeObserver } from 'helpers/mock_dom_observer';
import { fixTitle } from '~/tooltips';
import initDetailLayoutSidebars, {
  clickDetailLayoutSidebarToggle,
  sidebarToggleTooltip,
} from '~/detail_layout_sidebar';

jest.mock('~/tooltips');

describe('initDetailLayoutSidebars', () => {
  const SPACE_VAR = '--detail-layout-sidebar-space';
  let container;
  let sidebar;

  useFakeRequestAnimationFrame();
  const { trigger: triggerResize } = useMockResizeObserver();

  const findSidebar = () => document.querySelector('.js-detail-layout-sidebar');
  const getSpace = () => sidebar.style.getPropertyValue(SPACE_VAR);
  const setSidebarTop = (top) =>
    jest.spyOn(sidebar, 'getBoundingClientRect').mockReturnValue({ top });

  const setup = ({ insideScrollContainer = true } = {}) => {
    const layout = `
      <div class="gl-base-layout">
        <div class="gl-detail-layout-container">
          <aside class="gl-detail-layout-sidebar js-detail-layout-sidebar"></aside>
        </div>
      </div>`;
    setHTMLFixture(
      insideScrollContainer ? `<div class="panel-content-inner">${layout}</div>` : layout,
    );
    container = document.querySelector('.panel-content-inner');
    sidebar = findSidebar();
    if (container) jest.spyOn(container, 'getBoundingClientRect').mockReturnValue({ top: 0 });
  };

  afterEach(() => {
    resetHTMLFixture();
  });

  it('sets the space to the distance from the panel top to the sidebar top', () => {
    setup();
    setSidebarTop(120);

    initDetailLayoutSidebars();

    expect(getSpace()).toBe('120px');
  });

  it('re-measures when the panel scrolls', () => {
    setup();
    setSidebarTop(120);
    initDetailLayoutSidebars();

    setSidebarTop(40);
    container.dispatchEvent(new Event('scroll'));

    expect(getSpace()).toBe('40px');
  });

  it('re-measures when the layout above the sidebar changes size', () => {
    setup();
    setSidebarTop(120);
    initDetailLayoutSidebars();

    setSidebarTop(160);
    triggerResize(document.querySelector('.gl-base-layout'));

    expect(getSpace()).toBe('160px');
  });

  it('does nothing outside a panel', () => {
    setup({ insideScrollContainer: false });

    initDetailLayoutSidebars();

    expect(getSpace()).toBe('');
  });
});

describe('clickDetailLayoutSidebarToggle', () => {
  const findToggles = () => document.querySelectorAll('.js-detail-layout-sidebar-toggle');
  let onClick;
  let visible;

  const panel = (scrollContainerClass) => `
    <div class="js-paneled-view">
      <button class="js-detail-layout-sidebar-toggle"></button>
      <div class="panel-content-inner ${scrollContainerClass}"><a href="#">Link</a></div>
    </div>`;

  beforeEach(() => {
    onClick = jest.fn();
    visible = true;
    Element.prototype.checkVisibility = jest.fn(() => visible);
    setHTMLFixture(`${panel('js-static-panel-inner')}${panel('js-dynamic-panel-inner')}`);
    findToggles().forEach((toggle, index) =>
      toggle.addEventListener('click', () => onClick(index)),
    );
  });

  afterEach(() => {
    resetHTMLFixture();
    delete Element.prototype.checkVisibility;
  });

  it('clicks the toggle of the dynamic panel when nothing has focus', () => {
    expect(clickDetailLayoutSidebarToggle()).toBe(true);
    expect(onClick.mock.calls).toEqual([[1]]);
  });

  it('clicks the toggle of the panel that has focus', () => {
    document.querySelector('a').focus();

    expect(clickDetailLayoutSidebarToggle()).toBe(true);
    expect(onClick.mock.calls).toEqual([[0]]);
  });

  it('skips a hidden toggle', () => {
    visible = false;

    expect(clickDetailLayoutSidebarToggle()).toBe(false);
    expect(onClick).not.toHaveBeenCalled();
  });

  it('returns false without a toggle', () => {
    setHTMLFixture(`<div class="js-paneled-view"><div class="js-static-panel-inner"></div></div>`);

    expect(clickDetailLayoutSidebarToggle()).toBe(false);
  });
});

describe('HAML DetailLayout sidebar toggle', () => {
  const COLLAPSED_CLASS = 'gl-detail-layout-sidebar-collapsed';

  useFakeRequestAnimationFrame();
  useMockResizeObserver();

  const findContainer = () => document.querySelector('.gl-detail-layout-container');
  const findSidebar = () => document.querySelector('.js-detail-layout-sidebar');
  const findToggle = () => document.querySelector('.js-detail-layout-sidebar-toggle');

  const setup = ({ collapsible = true } = {}) => {
    setHTMLFixture(`
      <div class="js-paneled-view">
        <button class="js-detail-layout-sidebar-toggle selected" title="Hide sidebar"></button>
        <div class="panel-content-inner">
          <div class="gl-base-layout">
            <div class="gl-detail-layout-container ${collapsible ? 'gl-detail-layout-container-collapsible' : ''}">
              <aside class="gl-detail-layout-sidebar js-detail-layout-sidebar" tabindex="0">
                <div>Sidebar</div>
              </aside>
            </div>
          </div>
        </div>
      </div>`);
    initDetailLayoutSidebars();
  };

  beforeEach(() => {
    window.gon.keyboard_shortcuts_enabled = true;
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it('shows the shortcut in the tooltip and announces it', () => {
    setup();

    expect(findToggle().getAttribute('title')).toBe(
      'Hide sidebar <kbd class="flat gl-ml-1" aria-hidden="true">Ctrl+/</kbd>',
    );
    expect(findToggle().getAttribute('aria-keyshortcuts')).toBe('Control+/');
  });

  it('leaves the shortcut out when keyboard shortcuts are turned off', () => {
    window.gon.keyboard_shortcuts_enabled = false;
    setup();

    expect(findToggle().getAttribute('title')).toBe('Hide sidebar');
    expect(findToggle().hasAttribute('aria-keyshortcuts')).toBe(false);
  });

  it('collapses and expands the sidebar on click', () => {
    setup();

    findToggle().click();

    expect(findContainer().classList.contains(COLLAPSED_CLASS)).toBe(true);
    expect(findToggle().classList.contains('selected')).toBe(false);
    expect(findToggle().getAttribute('aria-label')).toBe('Show sidebar');
    expect(findToggle().getAttribute('title')).toBe(sidebarToggleTooltip(false));
    expect(findSidebar().hasAttribute('tabindex')).toBe(false);
    expect(fixTitle).toHaveBeenLastCalledWith(findToggle());

    findToggle().click();

    expect(findContainer().classList.contains(COLLAPSED_CLASS)).toBe(false);
    expect(findToggle().getAttribute('aria-label')).toBe('Hide sidebar');
    expect(findSidebar().getAttribute('tabindex')).toBe('0');
  });

  it('does not wire the toggle for a layout without one', () => {
    setup({ collapsible: false });

    findToggle().click();

    expect(findContainer().classList.contains(COLLAPSED_CLASS)).toBe(false);
  });
});
