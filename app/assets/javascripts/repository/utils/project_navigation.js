import { __ } from '~/locale';
import { staticBreadcrumbs } from '~/lib/utils/breadcrumbs_state';
import { setActiveNavItem } from '~/super_sidebar/utils';

const OVERVIEW = 'overview';
const REPOSITORY = 'repository';

const NAV_ITEM_IDS = {
  [OVERVIEW]: 'project_overview',
  [REPOSITORY]: 'files',
};

const navigationScope = ({ name = '' }) => {
  if (name.startsWith('treePath') || name.startsWith('blobPath')) return REPOSITORY;
  if (name === 'projectRoot') return OVERVIEW;
  return null;
};

/**
 * Tree and blob pages server-render Code > Repository as active and a "Repository"
 * breadcrumb; the project overview doesn't. Returns an `afterEach` hook that updates
 * the active section and keeps the breadcrumb URL current during client-side navigation.
 *
 * @param {Object} router The repository router, to resolve the breadcrumb link
 * @returns {Function} An `afterEach` navigation hook
 */
export const createProjectNavigationHook = (router) => {
  // Unset until the first navigation, which the server already rendered.
  let currentScope;

  return (to, from, failure) => {
    // VueRouterCompat sets the initial route synchronously, so a duplicate navigation
    // can report the server-rendered route as `from`.
    currentScope ||= navigationScope(from);
    if (failure) return;

    const scope = navigationScope(to);
    if (!scope) return;

    if (currentScope) {
      const { items } = staticBreadcrumbs;
      const scopeChanged = scope !== currentScope;

      if (items.length && scope === REPOSITORY) {
        const [pathAndQuery] = to.fullPath.split('#', 1);
        const { href } = router.resolve(pathAndQuery);
        staticBreadcrumbs.items = scopeChanged
          ? [...items, { text: __('Repository'), href }]
          : [...items.slice(0, -1), { ...items.at(-1), href }];
      } else if (items.length && scopeChanged) {
        staticBreadcrumbs.items = items.slice(0, -1);
      }

      if (scopeChanged) setActiveNavItem(NAV_ITEM_IDS[scope]);
    }

    currentScope = scope;
  };
};
