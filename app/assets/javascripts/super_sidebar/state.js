import { observable } from '~/lib/utils/observable';

export const sidebarState = observable('super_sidebar_state', {
  isCollapsed: false,
  isMobile: false,
  isIconOnly: false,
});

// Reactive so client-side routers can change the active item, see setActiveNavItem.
export const sidebarMenuState = observable('super_sidebar_menu_state', {
  items: [],
});
