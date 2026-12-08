import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { pinia } from '~/pinia/instance';
import apolloProvider from '~/repository/graphql';
import createRouter from '~/repository/router';
import createStore from '~/code_navigation/store';
import { highlight } from '~/highlight_js/workers/highlight_utils';
import HeaderArea from '~/repository/components/header_area.vue';
import RepositoryApp from '~/repository/components/app.vue';
import { parseRepositoryAppDataset } from '~/repository/utils/parse_repository_app_dataset';
import { initClientQueries } from '~/repository/utils/init_client_queries';
import {
  assignRouter,
  fullMount,
  screen,
  waitForElement,
  whenEnabled,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { setFeatureFlags, setLicensedFeatures } from 'ee_jest/integration/helpers/setup_utils';
import { resetPathLockState } from './handlers';

Vue.use(VueApollo);

// Does not need to match the recorded project's path: the handlers serve
// fixtures regardless of request variables, and Apollo normalizes by id.
export const PROJECT_FULL_PATH = 'gitlab-org/gitlab-test';
export const DEFAULT_BRANCH = 'master';

const PROJECT_BASE = `/${PROJECT_FULL_PATH}`;

// Mirrors app/assets/javascripts/repository/init_header_app.js
export async function mountHeaderArea({
  route = '/',
  currentRef = DEFAULT_BRANCH,
  glFeatures = {},
  glLicensedFeatures = {},
  downloadLinks = [],
  showWebIdeButton = true,
  provide = {},
} = {}) {
  resetPathLockState();

  setFeatureFlags({ ...glFeatures });
  setLicensedFeatures({ fileLocks: true, ...glLicensedFeatures });

  await apolloProvider.defaultClient.cache.reset();

  initClientQueries({
    projectPath: PROJECT_FULL_PATH,
    projectShortPath: 'gitlab-test',
    ref: currentRef,
    escapedRef: currentRef,
  });

  // Positional-args factory, and tests start at different routes/refs, so the
  // router is created per mount (its route patterns embed the ref).
  const router = assignRouter(() => createRouter(PROJECT_FULL_PATH, currentRef, 'GitLab Test'), {
    routerLocation: `${PROJECT_BASE}${route}`,
  });

  return fullMount(HeaderArea, {
    router,
    apolloProvider,
    global: { plugins: [pinia] },
    // VTU v1 stubs <transition> by default, which skips the JS hooks GlModal's
    // BModal relies on to leave its `isTransitioning` state — the second
    // open of the same modal then renders a disabled primary button. Real
    // transitions complete instantly in jsdom, so unstub them.
    stubs: { transition: false, 'transition-group': false },
    propsData: {
      projectPath: PROJECT_FULL_PATH,
      refType: null,
      currentRef,
      // The page passes the numeric id (TreeHelper#vue_tree_header_app_data), not a GraphQL id.
      projectId: '1',
    },
    provide: {
      canCollaborate: true,
      canEditTree: true,
      canPushCode: true,
      canPushToBranch: true,
      originalBranch: currentRef,
      selectedBranch: currentRef,
      newBranchPath: `${PROJECT_BASE}/-/branches/new`,
      newTagPath: `${PROJECT_BASE}/-/tags/new`,
      newBlobPath: `${PROJECT_BASE}/-/new/${DEFAULT_BRANCH}`,
      forkNewBlobPath: '',
      forkNewDirectoryPath: '',
      forkUploadBlobPath: '',
      uploadPath: `${PROJECT_BASE}/-/create/${DEFAULT_BRANCH}`,
      newDirPath: `${PROJECT_BASE}/-/create_dir/${DEFAULT_BRANCH}`,
      projectRootPath: PROJECT_BASE,
      comparePath: `${PROJECT_BASE}/-/compare`,
      isReadmeView: false,
      isFork: false,
      needsToFork: false,
      isGitpodEnabledForUser: false,
      isBlob: route.includes('/-/blob/'),
      showEditButton: true,
      showWebIdeButton,
      isGitpodEnabledForInstance: false,
      showPipelineEditorButton: false,
      webIdeUrl: `/-/ide/project${PROJECT_BASE}`,
      editUrl: '',
      pipelineEditorUrl: '',
      gitpodUrl: '',
      userPreferencesGitpodPath: '',
      userProfileEnableGitpodPath: '',
      httpUrl: 'http://localhost/gitlab-org/gitlab-test.git',
      xcodeUrl: '',
      sshUrl: 'ssh://git@localhost/gitlab-org/gitlab-test.git',
      kerberosUrl: '',
      downloadLinks,
      downloadArtifacts: [],
      isBinary: false,
      rootRef: DEFAULT_BRANCH,
      showNoSshKeyMessage: false,
      userSettingsSshKeysPath: '/-/user_settings/ssh_keys',
      customCodeDropdownClients: [],
      newWorkspacePath: '/-/remote_development/workspaces/new',
      organizationId: '1',
      ...provide,
    },
  });
}

// The test environment stubs IntersectionObserver as a no-op, so lazily rendered tree rows
// never appear. Call at describe level to treat every observed element as visible.
export const useAllVisibleIntersectionObserver = () => {
  let original;

  beforeEach(() => {
    original = window.IntersectionObserver;
    // Called with `new`, which returns this object.
    window.IntersectionObserver = function AllVisibleIntersectionObserver(callback) {
      const observer = {
        observe(target) {
          const rect = target.getBoundingClientRect();
          const entry = {
            target,
            isIntersecting: true,
            intersectionRatio: 1,
            boundingClientRect: rect,
            intersectionRect: rect,
            rootBounds: null,
            time: 0,
          };
          callback([entry], observer);
        },
        unobserve: () => {},
        disconnect: () => {},
        takeRecords: () => [],
      };
      return observer;
    };
  });

  afterEach(() => {
    window.IntersectionObserver = original;
  });
};

// jsdom has no Web Workers, and a missing worker makes the blob viewer fall back to the
// server-rendered viewer. This runs the worker's highlighting in process instead.
const createInProcessHighlightWorker = () => ({
  onmessage: null,
  postMessage({ requestId, fileType, content, language }) {
    return highlight(fileType, content, language).then((chunks) =>
      this.onmessage?.({ data: { requestId, chunks } }),
    );
  },
});

// Mirrors app/assets/javascripts/repository/init_repository_app.js. It can't go through
// registerBootstrappedApp: the bootstrap returns no app and starts a real Web Worker.
export async function mountRepositoryApp({ route = '/', dataset = {} } = {}) {
  resetPathLockState();
  setLicensedFeatures({ fileLocks: true });

  await apolloProvider.defaultClient.cache.reset();

  const { projectPath, projectShortPath, fullName, ref, escapedRef, props, provide } =
    parseRepositoryAppDataset({
      projectId: '1',
      projectPath: PROJECT_FULL_PATH,
      projectShortPath: 'gitlab-test',
      fullName: 'GitLab Test',
      ref: DEFAULT_BRANCH,
      escapedRef: DEFAULT_BRANCH,
      rootRef: DEFAULT_BRANCH,
      historyLink: `${PROJECT_BASE}/-/commits/${DEFAULT_BRANCH}`,
      projectRootPath: PROJECT_BASE,
      codeOwnersAvailable: 'false',
      downloadLinks: '[]',
      ...dataset,
    });

  initClientQueries({ projectPath, projectShortPath, ref, escapedRef });

  const router = assignRouter(() => createRouter(projectPath, escapedRef, fullName), {
    routerLocation: `${PROJECT_BASE}${route}`,
  });

  return fullMount(RepositoryApp, {
    router,
    apolloProvider,
    store: createStore(),
    stubs: { transition: false, 'transition-group': false },
    propsData: props,
    provide: { ...provide, highlightWorker: createInProcessHighlightWorker() },
    global: { plugins: [pinia] },
  });
}

export const mountTreeHeaderArea = (options = {}) =>
  mountHeaderArea({ route: `/-/tree/${DEFAULT_BRANCH}/encoding`, ...options });

export const mountBlobHeaderArea = ({ currentRef = DEFAULT_BRANCH, ...options } = {}) =>
  mountHeaderArea({ route: `/-/blob/${currentRef}/VERSION`, currentRef, ...options });

export const findCodeDropdownToggle = () =>
  document.querySelector('[data-testid="code-dropdown"] button');

const findDropdownGroupByLabel = (label) => screen.queryByText(label)?.closest('li') ?? null;

export const findDownloadSourceCodeGroup = () => findDropdownGroupByLabel('Download source code');

export const findDownloadDirectoryGroup = () => findDropdownGroupByLabel('Download directory');

export const findSshCloneItem = () => document.querySelector('[data-testid="copy-ssh-url-button"]');

// The header renders the dropdown twice (one per breakpoint); use the first.
export const findAddToTreeToggle = () => screen.queryAllByTestId('add-to-tree')[0] ?? null;

export const findAddToTreeItem = (name) => {
  const dropdown = findAddToTreeToggle()?.closest('.gl-new-dropdown');
  return dropdown ? (within(dropdown).queryByText(name)?.closest('a, button') ?? null) : null;
};

export const findWebIdeMenuItem = () => screen.queryByTestId('webide-menu-item');

export const findLockButton = () => screen.queryByTestId('lock-button');

export const findLockDisclosureToggle = () => screen.queryByTestId('lock-disclosure-toggle');

export const clickLockDisclosureToggle = async () => {
  const toggle = await waitForElement(findLockDisclosureToggle);
  toggle.click();
};

export const findLockDisclosureHeader = () => screen.queryByTestId('lock-disclosure-header');

export const findUnlockButton = () => screen.queryByTestId('unlock-button');

export const findNoPermissionMessage = () => screen.queryByTestId('no-permission-message');

export const findRelatedLockAlert = () => screen.queryByTestId('related-lock-alert');

export const findViewLockedPathButton = () => screen.queryByTestId('view-locked-path-button');

export const findLockUserCard = () => screen.queryByTestId('lock-user-card');

export const findLockUserLink = () => screen.queryByTestId('lock-user-link');

// GitLab UI stamps this testid on the disclosure's toggle button. Null guard
// because the finder is polled before the menu renders and within(null) throws.
export const findBlobOverflowMenuToggle = () => {
  const menu = screen.queryByTestId('blob-overflow-menu');
  return menu ? within(menu).queryByTestId('base-dropdown-toggle') : null;
};

export const findReplaceItem = () => screen.queryByTestId('replace');

export const findDeleteItem = () => screen.queryByTestId('delete');

export const findPermalinkItem = () => screen.queryByTestId('permalink');

// The Edit dropdown (web_ide_link.vue). Its open panel is portaled out of the
// dropdown root, so items are scoped through the toggle's aria-controls id
// instead of the component element — the Code dropdown also renders a
// "webide-menu-item", so unscoped queries could match the wrong menu.
export const findEditDropdown = () => screen.queryByTestId('action-dropdown');

export const findEditDropdownToggle = () => {
  const dropdown = findEditDropdown();
  return dropdown ? within(dropdown).queryByTestId('base-dropdown-toggle') : null;
};

// The toggle stays disabled while blob controls load, and a disabled toggle drops clicks.
export const findEnabledEditDropdownToggle = whenEnabled(findEditDropdownToggle);

const findEditDropdownPanel = () => {
  const toggle = findEditDropdownToggle();
  return toggle ? document.getElementById(toggle.getAttribute('aria-controls')) : null;
};

// Names are regexes: the accessible name also includes the secondary text and shortcut.
const findEditDropdownAction = (role, name) => {
  const panel = findEditDropdownPanel();
  return panel ? within(panel).queryByRole(role, { name }) : null;
};

export const findSingleFileEditorItem = () => findEditDropdownAction('link', /Edit single file/);

export const findWebIdeEditItem = () => findEditDropdownAction('button', /Web IDE/);

// The fork suggestion modal (fork_suggestion_modal.vue); its "message" and
// "fork" testids are generic, so scope the queries to the modal element.
const FORK_SUGGESTION_MODAL_SELECTOR = '#fork-suggestion-modal';

export const findForkSuggestionMessage = () =>
  document.querySelector(`${FORK_SUGGESTION_MODAL_SELECTOR} [data-testid="message"]`);

export const findForkSuggestionForkButton = () =>
  document.querySelector(`${FORK_SUGGESTION_MODAL_SELECTOR} [data-testid="fork"]`);

export const findForkSuggestionCancelButton = () =>
  document.querySelector(`${FORK_SUGGESTION_MODAL_SELECTOR} [data-testid="cancel"]`);
