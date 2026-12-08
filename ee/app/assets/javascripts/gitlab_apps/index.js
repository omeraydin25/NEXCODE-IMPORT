import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import AppLink from '~/gitlab_apps/components/app_link.vue';

const MOUNT_POINT_SELECTOR = '.js-gitlab-app-mountpoint';
const mountedMountPoints = new WeakSet();

const mountApps = (mountPoint, appsByMountPoint) => {
  const apps = appsByMountPoint[mountPoint.dataset.mountPoint];
  if (!Array.isArray(apps) || mountedMountPoints.has(mountPoint)) return;

  mountedMountPoints.add(mountPoint);

  apps.forEach((app) => {
    const el = document.createElement('div');
    mountPoint.appendChild(el);
    initVueApp({ el, name: 'GitlabAppLink', component: AppLink, props: { app } });
  });
};

const findMountPoints = (root) => [
  ...(root.matches?.(MOUNT_POINT_SELECTOR) ? [root] : []),
  ...root.querySelectorAll(MOUNT_POINT_SELECTOR),
];

const mountAllWithin = (root, appsByMountPoint) =>
  findMountPoints(root).forEach((el) => mountApps(el, appsByMountPoint));

/**
 * Mounts the apps of each mount point into its `.js-gitlab-app-mountpoint[data-mount-point]`
 * placeholders. Placeholders rendered by other Vue apps appear after page load, so new nodes
 * are watched for the lifetime of the page.
 */
export const initGitLabApps = (appsByMountPoint) => {
  mountAllWithin(document, appsByMountPoint);

  const observer = new MutationObserver((mutations) => {
    mutations.forEach(({ addedNodes }) => {
      addedNodes.forEach((node) => {
        if (node.nodeType === Node.ELEMENT_NODE) mountAllWithin(node, appsByMountPoint);
      });
    });
  });
  observer.observe(document.body, { childList: true, subtree: true });

  return observer;
};
