import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockResizeObserver } from 'helpers/mock_dom_observer';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { getCookie, removeCookie } from '~/lib/utils/common_utils';
import initPanelSidebar, {
  SIDEBAR_REMEMBERED_OPEN_CLASS,
  SIDEBAR_REMEMBERED_CLOSED_CLASS,
  SIDEBAR_OVERLAY_OPEN_CLASS,
  SIDEBAR_RESIZING_CLASS,
  SIDEBAR_WIDTH_CSS_VAR,
} from '~/panel_sidebar';
import PanelSidebarResizer from '~/vue_shared/components/panel_sidebar_resizer.vue';
import { hide as hideTooltip } from '~/tooltips';

jest.mock('~/lib/utils/vue3compat/init_vue_app');
jest.mock('~/tooltips');

describe('panel_sidebar', () => {
  const { trigger: triggerResize } = useMockResizeObserver();

  const resizer = `<div class="js-panel-sidebar-resizer" data-storage-key="sidebar_width"
    data-width="300" data-default-width="220" data-min-width="200" data-max-width="600"></div>`;

  const findPanel = () => document.querySelector('.js-paneled-view');
  const findPanelSidebar = () => document.querySelector('.panel-sidebar');
  const findSidebar = () => document.querySelector('.js-panel-sidebar');
  const findSidebarLink = () => document.querySelector('.js-sidebar-link');
  const findCloseButton = () => document.querySelector('.js-panel-sidebar-close');
  const findOpenButton = () => document.querySelector('.js-panel-sidebar-open');
  const findHeader = () => document.querySelector('.js-panel-header');
  const findContent = () => document.querySelector('.js-panel-content');

  const createFixture = ({ stateClass = '' } = {}) => {
    setHTMLFixture(`
      <div class="js-paneled-view ${stateClass}">
        <div class="panel-sidebar">
          <nav class="js-panel-sidebar" data-open-storage-key="sidebar_open">
            <button class="js-panel-sidebar-close"></button>
            <a href="#" class="js-sidebar-link">Link</a>
            ${resizer}
          </nav>
        </div>
        <div class="panel-header js-panel-header">
          <div class="panel-sidebar-toggle">
            <button class="js-panel-sidebar-open"></button>
          </div>
        </div>
        <div class="panel-content js-panel-content">
          <a href="#" class="js-content-link">Content</a>
        </div>
      </div>
    `);
  };

  const hasClass = (cls) => findPanel().classList.contains(cls);
  const isOverlayOpen = () => hasClass(SIDEBAR_OVERLAY_OPEN_CLASS);
  const isCovered = () => findHeader().hasAttribute('inert') && findContent().hasAttribute('inert');

  let destroy;

  const init = (options) => {
    createFixture(options);
    destroy = initPanelSidebar();
  };

  afterEach(() => {
    destroy?.();
    destroy = null;
    removeCookie('sidebar_open');
    removeCookie('sidebar_width');
    resetHTMLFixture();
  });

  it('does nothing without a panel sidebar', () => {
    setHTMLFixture('<div class="js-paneled-view"></div>');

    expect(() => initPanelSidebar()()).not.toThrow();
  });

  it('keeps the state the panel rendered with', () => {
    init({ stateClass: SIDEBAR_REMEMBERED_OPEN_CLASS });

    expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
  });

  describe('when the sidebar sits next to the content', () => {
    beforeEach(() => {
      init();
    });

    it('opens the sidebar, remembers it, and focuses the close button', () => {
      findOpenButton().click();

      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
      expect(hasClass(SIDEBAR_REMEMBERED_CLOSED_CLASS)).toBe(false);
      expect(getCookie('sidebar_open')).toBe('true');
      expect(document.activeElement).toBe(findCloseButton());
    });

    it('closes the sidebar, remembers it, and focuses the open button', () => {
      findOpenButton().click();
      findCloseButton().click();

      expect(hasClass(SIDEBAR_REMEMBERED_CLOSED_CLASS)).toBe(true);
      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(false);
      expect(getCookie('sidebar_open')).toBe('false');
      expect(document.activeElement).toBe(findOpenButton());
    });

    it('hides the tooltip of the clicked button', () => {
      findOpenButton().click();

      expect(hideTooltip).toHaveBeenCalledWith(findOpenButton());
    });

    it('leaves Escape alone', () => {
      findOpenButton().click();
      findSidebarLink().dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }),
      );

      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
    });

    it('stops listening after destroy', () => {
      destroy();
      findOpenButton().click();

      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(false);
    });
  });

  describe('when the sidebar overlays the content', () => {
    const pressEscape = () =>
      findSidebarLink().dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }),
      );

    beforeEach(() => {
      init({ stateClass: SIDEBAR_REMEMBERED_OPEN_CLASS });
      findPanelSidebar().style.position = 'absolute';
      findOpenButton().click();
    });

    it('opens the overlay without changing the remembered state, and makes the content inert', () => {
      expect(isOverlayOpen()).toBe(true);
      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
      expect(getCookie('sidebar_open')).toBeUndefined();
      expect(isCovered()).toBe(true);
      expect(document.activeElement).toBe(findCloseButton());
    });

    it('closes the overlay with the close button, and focuses the open button', () => {
      findCloseButton().click();

      expect(isOverlayOpen()).toBe(false);
      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
      expect(getCookie('sidebar_open')).toBeUndefined();
      expect(isCovered()).toBe(false);
      expect(document.activeElement).toBe(findOpenButton());
    });

    it('closes the overlay on Escape and focuses the open button', () => {
      pressEscape();

      expect(isOverlayOpen()).toBe(false);
      expect(isCovered()).toBe(false);
      expect(document.activeElement).toBe(findOpenButton());
    });

    it('closes the overlay on a click outside of the sidebar', () => {
      findContent().click();

      expect(isOverlayOpen()).toBe(false);
      expect(isCovered()).toBe(false);
    });

    it('stays open on a click inside the sidebar', () => {
      findSidebarLink().click();

      expect(isOverlayOpen()).toBe(true);
    });

    it('stays open on a click inside the sidebar that removes the clicked element', () => {
      findSidebarLink().addEventListener('click', (event) => event.currentTarget.remove());
      findSidebarLink().click();

      expect(isOverlayOpen()).toBe(true);
    });

    it('closes the overlay when the panel gets narrower', () => {
      triggerResize(findPanel(), { entry: { contentRect: { width: 900 } } });
      triggerResize(findPanel(), { entry: { contentRect: { width: 800 } } });

      expect(isOverlayOpen()).toBe(false);
      expect(isCovered()).toBe(false);
    });

    it('keeps the overlay open when the panel gets wider but still overlays', () => {
      triggerResize(findPanel(), { entry: { contentRect: { width: 900 } } });

      expect(isOverlayOpen()).toBe(true);
    });

    it('closes the overlay when the panel gets wide enough to fit the sidebar', () => {
      findPanelSidebar().style.position = '';
      triggerResize(findPanel(), { entry: { contentRect: { width: 1100 } } });

      expect(isOverlayOpen()).toBe(false);
      expect(isCovered()).toBe(false);
      expect(hasClass(SIDEBAR_REMEMBERED_OPEN_CLASS)).toBe(true);
    });

    it('keeps the overlay open when only the panel height changes', () => {
      triggerResize(findPanel(), { entry: { contentRect: { width: 0 } } });

      expect(isOverlayOpen()).toBe(true);
    });
  });

  describe('resizer', () => {
    const getEvents = () => initVueApp.mock.calls[0][0].events;

    beforeEach(async () => {
      init();
      await waitForPromises();
    });

    it('mounts the resizer with the options from the sidebar', () => {
      expect(initVueApp).toHaveBeenCalledWith(
        expect.objectContaining({
          el: document.querySelector('.js-panel-sidebar-resizer'),
          component: PanelSidebarResizer,
          props: {
            initialWidth: 300,
            defaultWidth: 220,
            minWidth: 200,
            maxWidth: 600,
            resizeLabel: 'Resize sidebar',
          },
        }),
      );
    });

    it('sets and remembers the width', () => {
      getEvents().input(350);

      expect(findSidebar().style.getPropertyValue(SIDEBAR_WIDTH_CSS_VAR)).toBe('350px');
      expect(getCookie('sidebar_width')).toBe('350');
    });

    it('rounds a fractional width, so the server can read it', () => {
      getEvents().input(312.7273);

      expect(getCookie('sidebar_width')).toBe('313');
    });

    it('sets the default width and forgets the remembered one on reset', () => {
      getEvents().input(350);
      getEvents().input(null);

      expect(findSidebar().style.getPropertyValue(SIDEBAR_WIDTH_CSS_VAR)).toBe('220px');
      expect(getCookie('sidebar_width')).toBeUndefined();
    });

    it('marks the sidebar as resizing between resize start and end', () => {
      getEvents()['resize-start']();

      expect(findSidebar().classList).toContain(SIDEBAR_RESIZING_CLASS);

      getEvents()['resize-end']();

      expect(findSidebar().classList).not.toContain(SIDEBAR_RESIZING_CLASS);
    });
  });
});
