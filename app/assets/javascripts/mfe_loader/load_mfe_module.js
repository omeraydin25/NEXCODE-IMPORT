import { createInstance } from '@module-federation/runtime';
import axios from '~/lib/utils/axios_utils';

// Track which remote names have already been registered so we don't re-register
// on every call. Keyed by scopeName since Module Federation identifies remotes
// by name, not by URL.
const registeredRemotes = new Map();

let federationInstance = null;

// Modules of this page that remotes declaring the same key (the Duo Chat MFE) use instead of
// their own fallbacks, which are at 0.0.0. On a tie the runtime keeps the remote's, so keep
// these versions above it. Each is loaded only when a remote consumes it.
// Marked `__esModule` so a remote's default import gets `default`: a webpack namespace has the
// marker, but a native one (Vite in development) does not.
const pageModule = (load) => ({
  version: '1.0.0',
  get: () => load().then((module) => () => ({ __esModule: true, ...module })),
  shareConfig: { singleton: true, requiredVersion: false },
});

const shared = {
  '~/behaviors/markdown/render_gfm': pageModule(() => import('~/behaviors/markdown/render_gfm')),
  '~/mfe_loader/issuable_popover': pageModule(() => import('./issuable_popover')),
  '~/tracking': pageModule(() => import('~/tracking')),
  // createDefaultClient, so a remote's client gets this page's link chain, cache defaults and
  // ActionCable consumer. The remote builds its own client with it, so it has its own cache.
  '~/lib/graphql': pageModule(() => import('~/lib/graphql')),
  // The page's axios, configured by axios_utils (CSRF header, captcha and session-expiry
  // interceptors). A remote's copy of axios_utils skips that setup once this page has run it.
  // Passed as `lib` so the runtime counts it as loaded: then a remote's axios at the same
  // version never replaces it.
  axios: {
    version: axios.VERSION,
    lib: () => axios,
    shareConfig: { singleton: true, requiredVersion: false },
  },
};

// Vue is not shared: the published remotes bundle their own. A remote sharing Vue would
// need plain Vue 3, not the monolith's @vue/compat in MODE 2.
function getFederationInstance() {
  federationInstance ??= createInstance({ name: 'gitlab', shared });
  return federationInstance;
}

/**
 * Load a module from a Module Federation remote container.
 *
 * Uses the MF 2.0 runtime API: registers the remote dynamically via
 * federation.registerRemotes() then resolves the module via loadRemote().
 *
 * The remote runs as first-party script, and CSP's 'strict-dynamic' puts no origin
 * limit on the scripts the runtime injects, so the remote must be same-origin
 * unless its origin is passed in `allowedOrigins` (e.g. the development server).
 *
 * @param {Object} options
 * @param {string} options.remoteUrl  - URL of the remote's mf-manifest.json
 * @param {string} options.scopeName  - Federation scope name (matches `name` in the MFE's federation config)
 * @param {string} options.modulePath - Exposed module path, e.g. './DuoChatApp'
 * @param {string[]} [options.allowedOrigins] - Cross-origin remotes to allow
 * @returns {Promise<object>} - The module's exports
 */
export async function loadMFEModule({ remoteUrl, scopeName, modulePath, allowedOrigins = [] }) {
  const { origin } = new URL(remoteUrl, window.location.origin);
  if (origin !== window.location.origin && !allowedOrigins.includes(origin)) {
    throw new Error(`MFE remote must be same-origin, got ${origin}`);
  }

  const federation = getFederationInstance();

  const knownEntry = registeredRemotes.get(scopeName);

  if (knownEntry !== remoteUrl) {
    // Register for the first time, or re-register with force if the URL changed
    // (e.g. after a deploy that rotates the remoteEntry hash).
    federation.registerRemotes([{ name: scopeName, entry: remoteUrl }], {
      force: knownEntry !== undefined,
    });
    registeredRemotes.set(scopeName, remoteUrl);
  }

  // loadRemote expects 'remoteName/exposedModule' — strip the leading './' that
  // the vite-plugin-federation / webpack MF convention uses in expose keys.
  const exposedModule = modulePath.replace(/^\.\//, '');

  return federation.loadRemote(`${scopeName}/${exposedModule}`);
}
