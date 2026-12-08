import { __ } from '~/locale';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { removeCookie, setCookie } from '~/lib/utils/common_utils';
import { hide as hideTooltip } from '~/tooltips';

const PANEL_SELECTOR = '.js-paneled-view';
const SIDEBAR_SELECTOR = '.js-panel-sidebar';
const RESIZER_SELECTOR = '.js-panel-sidebar-resizer';
const OPEN_BUTTON_SELECTOR = '.js-panel-sidebar-open';
const CLOSE_BUTTON_SELECTOR = '.js-panel-sidebar-close';
const COVERED_SELECTOR = ':scope > .js-panel-header, :scope > .js-panel-content';

// Keep in sync with app/components/layouts/static_panel_component.rb
export const SIDEBAR_WIDTH_CSS_VAR = '--panel-sidebar-width';
export const SIDEBAR_REMEMBERED_OPEN_CLASS = 'panel-sidebar-remembered-open';
export const SIDEBAR_REMEMBERED_CLOSED_CLASS = 'panel-sidebar-remembered-closed';
export const SIDEBAR_OVERLAY_OPEN_CLASS = 'panel-sidebar-overlay-open';
export const SIDEBAR_RESIZING_CLASS = 'panel-sidebar-resizing';

/**
 * Wires up the open and close buttons of the panel sidebar.
 *
 * From `lg`, the buttons open and close the sidebar and remember it. Below `lg` the sidebar
 * overlays the content (see layouts/panel.scss), and the buttons open and close the overlay
 * without remembering it. An open overlay closes on Escape, on a click outside it, and when the
 * panel gets narrower or wide enough to fit the sidebar. While it is open, the content it covers
 * is inert.
 *
 * @param {HTMLElement} panelEl
 * @param {HTMLElement} sidebarEl
 * @returns {Function} removes the listeners
 */
const initToggle = (panelEl, sidebarEl) => {
  const storageKey = sidebarEl.dataset.openStorageKey;
  const sidebarRegionEl = sidebarEl.parentElement;
  const coveredEls = panelEl.querySelectorAll(COVERED_SELECTOR);
  const getOpenButton = () => panelEl.querySelector(OPEN_BUTTON_SELECTOR);

  const isOverlay = () => window.getComputedStyle(sidebarRegionEl).position === 'absolute';
  const isOverlayOpen = () => panelEl.classList.contains(SIDEBAR_OVERLAY_OPEN_CLASS);

  const setOverlayOpen = (open) => {
    panelEl.classList.toggle(SIDEBAR_OVERLAY_OPEN_CLASS, open);
    coveredEls.forEach((el) => el.toggleAttribute('inert', open));
  };

  const setRememberedOpen = (open) => {
    panelEl.classList.toggle(SIDEBAR_REMEMBERED_OPEN_CLASS, open);
    panelEl.classList.toggle(SIDEBAR_REMEMBERED_CLOSED_CLASS, !open);
    setCookie(storageKey, open);
  };

  const onClick = (event) => {
    const buttonEl = event.target.closest(`${OPEN_BUTTON_SELECTOR}, ${CLOSE_BUTTON_SELECTOR}`);
    if (!buttonEl) return;

    const open = buttonEl.matches(OPEN_BUTTON_SELECTOR);
    hideTooltip(buttonEl);

    if (isOverlay()) {
      setOverlayOpen(open);
    } else {
      setRememberedOpen(open);
    }

    const focusEl = open ? sidebarEl.querySelector(CLOSE_BUTTON_SELECTOR) : getOpenButton();
    focusEl?.focus();
  };
  panelEl.addEventListener('click', onClick);

  const onOutsideClick = (event) => {
    if (!isOverlayOpen()) return;
    // The path is captured at dispatch, so a click on a node that its handler removed still counts
    const path = event.composedPath();
    if (path.includes(sidebarEl) || event.target.closest?.(OPEN_BUTTON_SELECTOR)) return;

    setOverlayOpen(false);
  };
  document.addEventListener('click', onOutsideClick);

  const onKeydown = (event) => {
    if (event.key !== 'Escape' || !isOverlayOpen()) return;

    setOverlayOpen(false);
    getOpenButton()?.focus();
  };
  sidebarEl.addEventListener('keydown', onKeydown);

  let lastWidth = panelEl.clientWidth;
  const resizeObserver = new ResizeObserver(([entry]) => {
    const { width } = entry.contentRect;
    if (width === lastWidth) return;

    const narrower = width < lastWidth;
    lastWidth = width;
    if (isOverlayOpen() && (narrower || !isOverlay())) setOverlayOpen(false);
  });
  resizeObserver.observe(panelEl);

  return () => {
    panelEl.removeEventListener('click', onClick);
    document.removeEventListener('click', onOutsideClick);
    sidebarEl.removeEventListener('keydown', onKeydown);
    resizeObserver.disconnect();
  };
};

const mountResizer = async (sidebarEl) => {
  const el = sidebarEl.querySelector(RESIZER_SELECTOR);
  if (!el) return;

  const { default: PanelSidebarResizer } =
    await import('~/vue_shared/components/panel_sidebar_resizer.vue');
  const { storageKey, width, defaultWidth, minWidth, maxWidth } = el.dataset;

  initVueApp({
    el,
    name: 'PanelSidebarResizerRoot',
    component: PanelSidebarResizer,
    props: {
      initialWidth: Number(width),
      defaultWidth: Number(defaultWidth),
      minWidth: Number(minWidth),
      maxWidth: Number(maxWidth),
      resizeLabel: __('Resize sidebar'),
    },
    events: {
      // A reset emits `null`, so the sidebar forgets the remembered width
      input: (newWidth) => {
        sidebarEl.style.setProperty(SIDEBAR_WIDTH_CSS_VAR, `${newWidth ?? defaultWidth}px`);

        if (newWidth === null) {
          removeCookie(storageKey);
        } else {
          setCookie(storageKey, Math.round(newWidth));
        }
      },
      'resize-start': () => sidebarEl.classList.add(SIDEBAR_RESIZING_CLASS),
      'resize-end': () => sidebarEl.classList.remove(SIDEBAR_RESIZING_CLASS),
    },
  });
};

/**
 * Wires up the panel sidebar that `Layouts::PanelSidebarComponent` renders, if the page has one.
 *
 * @returns {Function} removes the listeners
 */
export default function initPanelSidebar() {
  const sidebarEl = document.querySelector(SIDEBAR_SELECTOR);
  const panelEl = sidebarEl?.closest(PANEL_SELECTOR);
  if (!panelEl) return () => {};

  const destroy = initToggle(panelEl, sidebarEl);
  mountResizer(sidebarEl);

  return destroy;
}
