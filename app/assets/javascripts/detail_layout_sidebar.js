import { __ } from '~/locale';
import { sanitize } from '~/lib/dompurify';
import { getModifierKey } from '~/constants';
import { keysFor, TOGGLE_DETAIL_LAYOUT_SIDEBAR } from '~/behaviors/shortcuts/keybindings';
import { keyboardShortcutsDisabled } from '~/behaviors/shortcuts/shortcuts_disabled';
import { fixTitle } from '~/tooltips';
import { getDefaultScrollingPanel } from '~/lib/utils/panels';

export const SCROLL_CONTAINER_SELECTOR = '.panel-content-inner';
const SIDEBAR_SELECTOR = '.js-detail-layout-sidebar';
const LAYOUT_SELECTOR = '.gl-base-layout';
const PANEL_SELECTOR = '.js-paneled-view';
const TOGGLE_SELECTOR = '.js-detail-layout-sidebar-toggle';
const COLLAPSIBLE_CLASS = 'gl-detail-layout-container-collapsible';
const COLLAPSED_CLASS = 'gl-detail-layout-sidebar-collapsed';

const measureSidebarSpace = (sidebar, container) => {
  const containerRect = container.getBoundingClientRect();
  const style = window.getComputedStyle(sidebar);

  if (style.position !== 'sticky') {
    return sidebar.getBoundingClientRect().top - containerRect.top;
  }

  // Derived from the layout, not the sidebar's own rect, which can be stale mid-scroll.
  // The sticky inset applies to the border box, so the margin only affects naturalTop.
  const scrollportTop = containerRect.top + container.clientTop;
  const marginTop = parseFloat(style.marginTop) || 0;
  const inset = parseFloat(style.top);
  const naturalTop = sidebar.parentElement.getBoundingClientRect().top + marginTop;
  const stuckTop = Number.isNaN(inset) ? -Infinity : scrollportTop + inset;

  return Math.max(naturalTop, stuckTop) - scrollportTop;
};

// Caps the sidebar's height, see `--detail-layout-sidebar-space` in detail_layout.scss
export const syncSidebarSpace = (sidebar, container) => {
  const space = measureSidebarSpace(sidebar, container);
  sidebar.style.setProperty('--detail-layout-sidebar-space', `${Math.max(space, 0)}px`);
};

export const sidebarToggleLabel = (showSidebar) =>
  showSidebar ? __('Hide sidebar') : __('Show sidebar');

const sidebarToggleKeys = () =>
  keyboardShortcutsDisabled() ? null : keysFor(TOGGLE_DETAIL_LAYOUT_SIDEBAR)[0];

export const sidebarToggleTooltip = (showSidebar) => {
  const label = sidebarToggleLabel(showSidebar);
  const keys = sidebarToggleKeys();
  if (!keys) return label;

  const key = keys.replace('mod+', getModifierKey());
  return sanitize(`${label} <kbd class="flat gl-ml-1" aria-hidden="true">${key}</kbd>`);
};

export const sidebarToggleAriaKeyshortcuts = () => {
  // eslint-disable-next-line @gitlab/require-i18n-strings -- aria-keyshortcuts key names
  const key = getModifierKey(true) === '⌘' ? 'Meta' : 'Control';
  return sidebarToggleKeys()?.replace('mod', key) ?? null;
};

// Clicks the sidebar toggle of the focused panel, otherwise of the default one (the dynamic
// panel when it's open). Pages can hide the toggle on narrow panels, so a hidden one is skipped.
export const clickDetailLayoutSidebarToggle = () => {
  const panels = [document.activeElement, getDefaultScrollingPanel()].map((el) =>
    el?.closest(PANEL_SELECTOR),
  );
  const toggle = panels.map((panel) => panel?.querySelector(TOGGLE_SELECTOR)).find(Boolean);
  if (!toggle?.checkVisibility()) return false;

  toggle.click();
  return true;
};

// Keep in sync with the sidebar toggle in detail_layout.vue
const initSidebarToggle = (sidebar) => {
  const container = sidebar.parentElement;
  const toggle = sidebar.closest(PANEL_SELECTOR)?.querySelector(TOGGLE_SELECTOR);
  if (!toggle || !container?.classList.contains(COLLAPSIBLE_CLASS)) return;

  const render = () => {
    const show = !container.classList.contains(COLLAPSED_CLASS);
    toggle.classList.toggle('selected', show);
    toggle.setAttribute('aria-label', sidebarToggleLabel(show));
    toggle.setAttribute('title', sidebarToggleTooltip(show));
    fixTitle(toggle);
    if (show) {
      sidebar.setAttribute('tabindex', '0');
    } else {
      sidebar.removeAttribute('tabindex');
    }
  };

  toggle.addEventListener('click', () => {
    container.classList.toggle(COLLAPSED_CLASS);
    render();
  });

  const ariaKeyshortcuts = sidebarToggleAriaKeyshortcuts();
  if (ariaKeyshortcuts) toggle.setAttribute('aria-keyshortcuts', ariaKeyshortcuts);
  render();
};

const initSidebar = (sidebar) => {
  initSidebarToggle(sidebar);

  const container = sidebar.closest(SCROLL_CONTAINER_SELECTOR);
  if (!container) return;

  let frame;
  const schedule = () => {
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(() => syncSidebarSpace(sidebar, container));
  };

  container.addEventListener('scroll', schedule, { passive: true });
  window.addEventListener('resize', schedule);
  if (typeof ResizeObserver !== 'undefined') {
    new ResizeObserver(schedule).observe(sidebar.closest(LAYOUT_SELECTOR) ?? sidebar.parentElement);
  }

  syncSidebarSpace(sidebar, container);
};

// For the HAML DetailLayout. detail_layout.vue wires its own sidebar.
export default () => {
  document.querySelectorAll(SIDEBAR_SELECTOR).forEach((sidebar) => initSidebar(sidebar));
};
