import { updateActiveNavigation } from './dom_utils';

export const extractNavScopeFromRoute = (route) => {
  // The first matched object is always the top level nav element
  const topLevelRoute = route?.matched?.[0];
  // Lets a route highlight a sidebar link whose href doesn't end with the route's own segment
  if (topLevelRoute?.meta?.navScope) return topLevelRoute.meta.navScope;

  const segments = topLevelRoute?.path?.split('/') || [];
  return segments.length > 1 ? segments[1] : '';
};

export const activeNavigationWatcher = (to, from, next) => {
  const currentScope = extractNavScopeFromRoute(to);
  const oldScope = extractNavScopeFromRoute(from);

  if (from?.matched.length === 0 || currentScope !== oldScope) {
    updateActiveNavigation(currentScope);
  }

  next();
};
