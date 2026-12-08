import { GlBreadcrumb } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMount } from '@vue/test-utils';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import BlobPage from '~/repository/pages/blob.vue';
import IndexPage from '~/repository/pages/index.vue';
import TreePage from '~/repository/pages/tree.vue';
import waitForPromises from 'helpers/wait_for_promises';
import createRouter from '~/repository/router';
import { getMatchedComponents } from '~/lib/utils/vue3compat/vue_router';
import { setTitle } from '~/repository/utils/title';
import { staticBreadcrumbs } from '~/lib/utils/breadcrumbs_state';
import { sidebarMenuState } from '~/super_sidebar/state';

const projectPath = 'group/project';

jest.mock('~/repository/utils/title');
jest.mock('jh_else_ce/repository/components/tree_content.vue', () => ({
  name: 'TreeContent',
  template: '<div></div>',
}));
jest.mock('~/repository/components/blob_content_viewer.vue', () => ({
  name: 'BlobContentViewer',
  template: '<div></div>',
}));
jest.mock('~/repository/mixins/preload', () => ({
  default: {},
}));
jest.mock('~/repository/utils/dom');

describe('Repository router spec', () => {
  const overviewBreadcrumbs = [
    { text: 'Group', href: '/group' },
    { text: 'Project', href: '/group/project' },
  ];
  const activeNavItemIds = () =>
    sidebarMenuState.items
      .flatMap((section) => [section, ...section.items])
      .filter((item) => item.is_active)
      .map(({ id }) => id);

  const mountBreadcrumbs = (options) =>
    mountExtended(
      {
        render(h) {
          return h(GlBreadcrumb, {
            props: { items: staticBreadcrumbs.items, autoResize: false },
          });
        },
      },
      options,
    );

  it.each`
    path                         | branch          | component    | componentName
    ${'/'}                       | ${'main'}       | ${IndexPage} | ${'IndexPage'}
    ${'/tree/main'}              | ${'main'}       | ${TreePage}  | ${'TreePage'}
    ${'/tree/feat(test)'}        | ${'feat(test)'} | ${TreePage}  | ${'TreePage'}
    ${'/-/tree/main'}            | ${'main'}       | ${TreePage}  | ${'TreePage'}
    ${'/-/tree/main/app/assets'} | ${'main'}       | ${TreePage}  | ${'TreePage'}
    ${'/-/blob/main/file.md'}    | ${'main'}       | ${BlobPage}  | ${'BlobPage'}
  `('sets component as $componentName for path "$path"', ({ path, component, branch }) => {
    const router = createRouter(projectPath, branch);

    const componentsForRoute = getMatchedComponents(router, path);

    expect(componentsForRoute).toEqual([component]);
  });

  describe('Storing Web IDE path globally', () => {
    let originalGl;

    beforeEach(() => {
      originalGl = window.gl;
    });

    afterEach(() => {
      window.gl = originalGl;
    });

    it.each`
      path                         | branch          | expectedPath
      ${'/'}                       | ${'main'}       | ${`/-/ide/project/${projectPath}/edit/main/-/`}
      ${'/tree/main'}              | ${'main'}       | ${`/-/ide/project/${projectPath}/edit/main/-/`}
      ${'/tree/feat(test)'}        | ${'feat(test)'} | ${`/-/ide/project/${projectPath}/edit/feat(test)/-/`}
      ${'/-/tree/main'}            | ${'main'}       | ${`/-/ide/project/${projectPath}/edit/main/-/`}
      ${'/-/tree/main/app/assets'} | ${'main'}       | ${`/-/ide/project/${projectPath}/edit/main/-/app/assets/`}
      ${'/-/blob/main/file.md'}    | ${'main'}       | ${`/-/ide/project/${projectPath}/edit/main/-/file.md`}
    `(
      'generates the correct Web IDE url for $path',
      async ({ path, branch, expectedPath } = {}) => {
        const router = createRouter(projectPath, branch);

        await router.push(path);
        expect(window.gl.webIDEPath).toBe(expectedPath);
      },
    );
  });

  describe('Setting page title', () => {
    const projectName = 'Project Name';
    const branch = 'main';

    it.each`
      path                         | expectedPathParam
      ${'/'}                       | ${''}
      ${'/tree/main'}              | ${''}
      ${'/-/tree/main/app/assets'} | ${'app/assets'}
      ${'/-/blob/main/file.md'}    | ${'file.md'}
    `('sets title with correct parameters for $path', async ({ path, expectedPathParam }) => {
      const router = createRouter(projectPath, branch, projectName);

      await router.push(path);

      expect(setTitle).toHaveBeenCalledWith(expectedPathParam, branch, projectName);
    });

    it.each`
      baseRef               | expectedTitleRef
      ${'feature/%23123'}   | ${'feature/#123'}
      ${'feat%2520special'} | ${'feat%20special'}
    `(
      'sets title with the decoded ref for base ref $baseRef',
      async ({ baseRef, expectedTitleRef }) => {
        const router = createRouter(projectPath, baseRef, projectName);

        await router.push(`/-/tree/${baseRef}/app`);

        expect(setTitle).toHaveBeenCalledWith('app', expectedTitleRef, projectName);
      },
    );
  });

  describe('Branch names with special characters', () => {
    it.each`
      path                                   | branch               | component   | componentName
      ${'/-/tree/issues/%23101'}             | ${'issues/#101'}     | ${TreePage} | ${'TreePage'}
      ${'/-/blob/issues/%23101/file.txt'}    | ${'issues/#101'}     | ${BlobPage} | ${'BlobPage'}
      ${'/-/tree/feat%23test'}               | ${'feat#test'}       | ${TreePage} | ${'TreePage'}
      ${'/-/blob/feat%23test/README.md'}     | ${'feat#test'}       | ${BlobPage} | ${'BlobPage'}
      ${'/-/tree/improve%2Fawesome'}         | ${'improve/awesome'} | ${TreePage} | ${'TreePage'}
      ${'/-/tree/improve%2Fawesome/app'}     | ${'improve/awesome'} | ${TreePage} | ${'TreePage'}
      ${'/-/blob/improve%2Fawesome/file.md'} | ${'improve/awesome'} | ${BlobPage} | ${'BlobPage'}
    `(
      'encodes special characters in branch "$branch" and matches path "$path" to $componentName',
      ({ path, component, branch }) => {
        const router = createRouter(projectPath, branch);

        const componentsForRoute = getMatchedComponents(router, path);

        expect(componentsForRoute).toEqual([component]);
      },
    );
  });

  describe('Refs encoded differently from the base ref', () => {
    // `escape_path` output for the branch `!@#$%/)(&amp;()`
    const ampBaseRef = '!@%23$%25/)(&amp;()';

    it.each`
      path                                                | baseRef       | expectedPath                                | component
      ${'/-/tree/!%40%23%24%25/)(%26amp%3B()'}            | ${ampBaseRef} | ${'/-/tree/!@%23$%25/)(&amp;()'}            | ${TreePage}
      ${'/-/tree/!%40%23%24%25/)(%26amp%3B()/app/assets'} | ${ampBaseRef} | ${'/-/tree/!@%23$%25/)(&amp;()/app/assets'} | ${TreePage}
      ${'/-/blob/!%40%23%24%25/)(%26amp%3B()/README.md'}  | ${ampBaseRef} | ${'/-/blob/!@%23$%25/)(&amp;()/README.md'}  | ${BlobPage}
      ${'/-/blob/!%40%23%24%25%2F)(%26amp%3B()/a%20b.md'} | ${ampBaseRef} | ${'/-/blob/!@%23$%25/)(&amp;()/a%20b.md'}   | ${BlobPage}
      ${'/tree/%6Dain/app'}                               | ${'main'}     | ${'/tree/main/app'}                         | ${TreePage}
    `('redirects $path to $expectedPath', async ({ path, baseRef, expectedPath, component }) => {
      const router = createRouter(projectPath, baseRef);

      await router.push(`${path}?ref_type=heads`);

      expect(router.currentRoute.path).toBe(expectedPath);
      expect(router.currentRoute.query).toEqual({ ref_type: 'heads' });
      expect(getMatchedComponents(router, router.currentRoute.path)).toEqual([component]);
    });

    it('redirects on the initial page load and updates the URL', () => {
      window.history.replaceState(
        null,
        '',
        `/${projectPath}/-/tree/!%40%23%24%25/)(%26amp%3B()/app`,
      );

      const router = createRouter(projectPath, ampBaseRef);

      expect(router.currentRoute.path).toBe('/-/tree/!@%23$%25/)(&amp;()/app');
      expect(window.location.pathname).toBe(`/${projectPath}/-/tree/!@%23$%25/)(&amp;()/app`);
    });

    it.each`
      description                | path
      ${'a different ref'}       | ${'/-/tree/other/app'}
      ${'a non-repository path'} | ${'/-/wikis/main'}
    `('does not redirect $description', async ({ path }) => {
      const router = createRouter(projectPath, 'main');

      await router.push(path);

      expect(router.currentRoute.name).toBe('notFound');
      expect(router.currentRoute.path).toBe(path);
    });
  });

  describe('Container layout toggle', () => {
    const setupContainer = (initialClasses = 'container-fluid') => {
      document.body.innerHTML = `<div class="${initialClasses}"><main id="content-body"></main></div>`;
      return document.getElementById('content-body').parentElement;
    };

    afterEach(() => {
      document.body.innerHTML = '';
    });

    it('adds repository-max-width when navigating to a tree route', async () => {
      const containerEl = setupContainer('container-fluid container-limited');
      const router = createRouter(projectPath, 'main');

      await router.push('/-/tree/main/app');

      expect(containerEl.classList.contains('repository-max-width')).toBe(true);
      expect(containerEl.classList.contains('container-limited')).toBe(true);
    });

    it('adds repository-max-width when navigating to a blob route', async () => {
      const containerEl = setupContainer('container-fluid container-limited');
      const router = createRouter(projectPath, 'main');

      await router.push('/-/blob/main/file.md');

      expect(containerEl.classList.contains('repository-max-width')).toBe(true);
    });

    it('removes repository-max-width when returning to project root from a tree route', async () => {
      const containerEl = setupContainer('container-fluid container-limited repository-max-width');
      const router = createRouter(projectPath, 'main');

      await router.push('/-/tree/main/app');
      expect(containerEl.classList.contains('repository-max-width')).toBe(true);

      await router.push('/');
      expect(containerEl.classList.contains('repository-max-width')).toBe(false);
      expect(containerEl.classList.contains('container-limited')).toBe(true);
    });

    it('does not alter a Fluid layout container when navigating between routes', async () => {
      const containerEl = setupContainer('container-fluid');
      const router = createRouter(projectPath, 'main');

      await router.push('/-/tree/main/app');
      expect(containerEl.classList.contains('container-limited')).toBe(false);

      await router.push('/');
      expect(containerEl.classList.contains('container-limited')).toBe(false);
      expect(containerEl.classList.contains('repository-max-width')).toBe(false);
    });

    it('does not throw when #content-body is absent from the DOM', async () => {
      const router = createRouter(projectPath, 'main');

      await expect(router.push('/-/tree/main/app')).resolves.not.toThrow();
    });

    describe('when navigating to a non-repository path (catch-all route)', () => {
      it('does not throw and defaults to the tree (closing slash) Web IDE path', async () => {
        const containerEl = setupContainer('container-fluid repository-max-width');
        const router = createRouter(projectPath, 'main');

        await expect(router.push('/-/wikis/home')).resolves.not.toThrow();

        expect(window.gl.webIDEPath).toBe(`/-/ide/project/${projectPath}/edit/main/-/`);
        expect(setTitle).toHaveBeenCalledWith('', 'main', undefined);
        expect(containerEl.classList.contains('repository-max-width')).toBe(false);
      });
    });
  });

  describe('when loading a tree route directly', () => {
    const initialPath = `/${projectPath}/-/tree/main/app`;
    let originalUrl;
    let originalHistoryState;

    beforeEach(() => {
      originalUrl = window.location.href;
      originalHistoryState = window.history.state;
      window.history.replaceState(null, '', initialPath);

      sidebarMenuState.items = [
        { id: 'project_overview', is_active: false, items: [] },
        { id: 'code_menu', is_active: true, items: [{ id: 'files', is_active: true }] },
      ];
      staticBreadcrumbs.items = [...overviewBreadcrumbs, { text: 'Repository', href: initialPath }];
    });

    afterEach(() => {
      window.history.replaceState(originalHistoryState, '', originalUrl);
      sidebarMenuState.items = [];
      staticBreadcrumbs.items = [];
    });

    it('updates the server-rendered Repository breadcrumb after navigation', async () => {
      const router = createRouter(projectPath, 'main');
      const breadcrumbs = mountBreadcrumbs({ router });

      await waitForPromises();
      expect(router.currentRoute.path).toBe('/-/tree/main/app');
      expect(breadcrumbs.findByRole('link', { name: 'Repository' }).attributes('href')).toBe(
        initialPath,
      );

      await router.push('/-/tree/main/doc');
      await nextTick();

      expect(breadcrumbs.findByRole('link', { name: 'Repository' }).attributes('href')).toBe(
        `/${projectPath}/-/tree/main/doc`,
      );
      expect(activeNavItemIds()).toEqual(['code_menu', 'files']);
    });
  });

  describe('Project navigation', () => {
    let router;

    beforeEach(async () => {
      sidebarMenuState.items = [
        { id: 'project_overview', is_active: true, items: [] },
        { id: 'code_menu', is_active: false, items: [{ id: 'files', is_active: false }] },
      ];
      staticBreadcrumbs.items = overviewBreadcrumbs;

      router = createRouter(projectPath, 'main');
      await router.push('/');
    });

    afterEach(() => {
      sidebarMenuState.items = [];
      staticBreadcrumbs.items = [];
    });

    it('keeps the server-rendered navigation on the first route', () => {
      expect(staticBreadcrumbs.items).toEqual(overviewBreadcrumbs);
      expect(activeNavItemIds()).toEqual(['project_overview']);
    });

    describe.each(['/-/tree/main/app', '/-/blob/main/file.md'])(
      'when navigating from the overview to %s',
      (path) => {
        beforeEach(async () => {
          await router.push(path);
        });

        it('adds the Repository breadcrumb', () => {
          expect(staticBreadcrumbs.items).toEqual([
            ...overviewBreadcrumbs,
            { text: 'Repository', href: `/${projectPath}${path}` },
          ]);
        });

        it('makes Code > Repository the active sidebar item', () => {
          expect(activeNavItemIds()).toEqual(['code_menu', 'files']);
        });

        describe('and back to the overview', () => {
          beforeEach(async () => {
            await router.push('/');
          });

          it('restores the overview navigation', () => {
            expect(staticBreadcrumbs.items).toEqual(overviewBreadcrumbs);
            expect(activeNavItemIds()).toEqual(['project_overview']);
          });
        });
      },
    );

    const encodedBlobPath = '/-/blob/main/app/other%20%23file.md?ref_type=h%65ads&plain=1';

    it.each`
      from                      | to                                               | breadcrumbPath
      ${'/-/tree/main/app'}     | ${'/-/tree/main/doc'}                            | ${'/-/tree/main/doc'}
      ${'/-/tree/main/app'}     | ${'/-/blob/main/app/file.md?ref_type=heads#L12'} | ${'/-/blob/main/app/file.md?ref_type=heads'}
      ${'/-/blob/main/file.md'} | ${'/-/blob/main/other%20file.md'}                | ${'/-/blob/main/other%20file.md'}
      ${'/-/blob/main/file.md'} | ${`${encodedBlobPath}#L12`}                      | ${encodedBlobPath}
    `(
      'updates the Repository breadcrumb link when navigating from $from to $to',
      async ({ from, to, breadcrumbPath }) => {
        const breadcrumbs = mountBreadcrumbs();
        await router.push(from);
        await router.push(to);

        await nextTick();

        expect(breadcrumbs.findByRole('link', { name: 'Repository' }).attributes('href')).toBe(
          `/${projectPath}${breadcrumbPath}`,
        );
        expect(router.currentRoute.fullPath).toBe(to);
        expect(activeNavItemIds()).toEqual(['code_menu', 'files']);
      },
    );

    it('keeps the Repository breadcrumb link when navigation is aborted', async () => {
      await router.push('/-/tree/main/app');
      router.beforeEach(() => false);

      await router.push('/-/blob/main/app/file.md');

      expect(staticBreadcrumbs.items).toEqual([
        ...overviewBreadcrumbs,
        { text: 'Repository', href: `/${projectPath}/-/tree/main/app` },
      ]);
    });

    describe('when navigating to a non-repository path (catch-all route)', () => {
      beforeEach(async () => {
        await router.push('/-/wikis/home');
      });

      it('keeps the navigation', () => {
        expect(staticBreadcrumbs.items).toEqual(overviewBreadcrumbs);
        expect(activeNavItemIds()).toEqual(['project_overview']);
      });
    });
  });

  describe('Redirect notice dismissal', () => {
    const setupFlash = (html = '<div class="flash-notice">doc does not exist</div>') => {
      document.body.innerHTML = `<div class="flash-container">${html}</div>`;
    };
    const findNotice = () => document.querySelector('.flash-notice');

    afterEach(() => {
      document.body.innerHTML = '';
    });

    it('keeps the notice after the initial navigation', async () => {
      setupFlash();
      createRouter(projectPath, 'main');

      // The router resolves its initial route asynchronously on creation
      await waitForPromises();

      expect(findNotice()).not.toBeNull();
    });

    it.each`
      description        | path
      ${'a tree route'}  | ${'/-/tree/main/app'}
      ${'a blob route'}  | ${'/-/blob/main/file.md'}
      ${'the catch-all'} | ${'/-/wikis/home'}
    `('removes the notice when navigating to $description', async ({ path }) => {
      setupFlash();
      const router = createRouter(projectPath, 'main');

      await router.push(path);

      expect(findNotice()).toBeNull();
    });

    it('leaves other flash types in place', async () => {
      setupFlash('<div class="flash-notice"></div><div class="flash-alert"></div>');
      const router = createRouter(projectPath, 'main');

      await router.push('/-/tree/main/app');

      expect(findNotice()).toBeNull();
      expect(document.querySelector('.flash-alert')).not.toBeNull();
    });

    it('does not remove a notice added after the router was created', async () => {
      setupFlash('');
      const router = createRouter(projectPath, 'main');
      document.querySelector('.flash-container').innerHTML = '<div class="flash-notice"></div>';

      await router.push('/-/tree/main/app');

      expect(findNotice()).not.toBeNull();
    });

    it('does not throw when there is no flash container', async () => {
      const router = createRouter(projectPath, 'main');

      await expect(router.push('/-/tree/main/app')).resolves.not.toThrow();
    });
  });

  describe('Component reactivity with route changes', () => {
    const BRANCH = 'master';
    const REF_TYPE = 'heads';

    const createRouterAndNavigate = async (initialRoute) => {
      const router = createRouter(projectPath, BRANCH);
      await router.push(initialRoute);
      return router;
    };

    const mountBlobPage = (router, path) =>
      shallowMount(BlobPage, {
        router,
        propsData: {
          path,
          projectPath,
          refType: REF_TYPE,
        },
      });

    it.each`
      component     | initialRoute                  | initialPath    | targetRoute                     | targetPath       | description
      ${'BlobPage'} | ${'/-/blob/master/README.md'} | ${'README.md'} | ${'/-/tree/master/'}            | ${'/'}           | ${'file to root'}
      ${'BlobPage'} | ${'/-/blob/master/README.md'} | ${'README.md'} | ${'/-/blob/master/ADOPTERS.md'} | ${'ADOPTERS.md'} | ${'between files'}
    `(
      '$component computedPath updates when route changes from $description',
      async ({ initialRoute, initialPath, targetRoute, targetPath }) => {
        const router = await createRouterAndNavigate(initialRoute);
        const wrapper = mountBlobPage(router, initialPath);

        await nextTick();

        expect(wrapper.vm.computedPath).toBe(initialPath);
        expect(wrapper.vm.$route.path).toBe(initialRoute);
        expect(wrapper.vm.$route.params.path).toBe(initialPath);

        await router.push(targetRoute);
        await nextTick();

        expect(wrapper.vm.$route.path).toBe(targetRoute);
        // Vue Router 4 returns '' for optional params with no value
        expect(wrapper.vm.$route.params.path).toBe(targetPath === '/' ? '' : targetPath);
        expect(wrapper.vm.computedPath).toBe(targetPath);
      },
    );

    it('TreePage isRoot computed updates when navigating to/from root', async () => {
      const router = createRouter(projectPath, BRANCH);
      const wrapper = shallowMount(TreePage, {
        router,
        propsData: {
          path: projectPath,
          refType: REF_TYPE,
        },
        data() {
          return {
            loadingPath: '',
          };
        },
      });

      await router.push('/-/tree/master/');
      await nextTick();
      expect(wrapper.vm.isRoot).toBe(true);

      await router.push('/-/blob/master/README.md');
      await nextTick();
      expect(wrapper.vm.isRoot).toBe(false);

      await router.push('/-/tree/master/');
      await nextTick();

      expect(wrapper.vm.isRoot).toBe(true);
    });
  });
});
