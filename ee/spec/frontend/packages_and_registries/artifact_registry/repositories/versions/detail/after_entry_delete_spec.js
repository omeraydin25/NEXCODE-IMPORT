import Vue from 'vue';
import VueRouter from 'vue-router';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { navigateAfterEntryDelete } from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/after_entry_delete';

jest.mock('~/sentry/sentry_browser_wrapper');
Vue.use(VueRouter);

describe('navigateAfterEntryDelete', () => {
  const variables = { name: 'releases', artifactId: 'artifact' };
  const error = new Error('Unavailable');
  const read = (repository) =>
    Promise.resolve({ data: { organization: { artifactRegistryRepository: repository } } });
  let router;
  let toast;

  beforeEach(async () => {
    router = new VueRouter({
      mode: 'abstract',
      routes: [
        { name: 'repository_detail', path: '/:id', component: {} },
        { name: 'artifact_versions', path: '/:id/:artifactId', component: {} },
        { path: '/:id/:artifactId/:entry' },
      ],
    });
    await router.push('/releases/artifact/version');
    toast = { show: jest.fn() };
  });

  describe.each([
    {
      scenario: 'npm package survives',
      format: 'NPM',
      query: () => read({ package: {}, image: null }),
      expectedPath: '/releases/artifact',
      notices: [],
    },
    {
      scenario: 'image survives',
      format: 'OCI',
      query: () => read({ image: {}, package: null }),
      expectedPath: '/releases/artifact',
      notices: [],
    },
    {
      scenario: 'npm package is removed',
      format: 'NPM',
      query: () => read({ package: null }),
      expectedPath: '/releases',
      notices: ['Package was removed because it has no versions left.'],
    },
    {
      scenario: 'image is removed',
      format: 'OCI',
      query: () => read({ image: null }),
      expectedPath: '/releases',
      notices: ['Image was removed because it has no manifests left.'],
    },
    {
      scenario: 'parent read fails',
      format: 'NPM',
      query: () => Promise.reject(error),
      expectedPath: '/releases',
      notices: [],
    },
  ])('when the $scenario', ({ format, query, expectedPath, notices }) => {
    it('navigates to the expected page and announces only a confirmed removal', async () => {
      await navigateAfterEntryDelete({ apollo: { query }, router, toast, variables, format });
      expect(router.currentRoute.path).toBe(expectedPath);
      expect(toast.show.mock.calls.flat()).toEqual(notices);
    });

    it('stays on the detail page without announcing removal if a guard aborts navigation', async () => {
      router.beforeEach((to, from, next) => next(false));
      await navigateAfterEntryDelete({ apollo: { query }, router, toast, variables, format });
      expect(router.currentRoute.path).toBe('/releases/artifact/version');
      expect(toast.show).not.toHaveBeenCalled();
    });

    it('leaves a user who navigated away on the new page', async () => {
      let release;
      const pending = new Promise((resolve) => {
        release = resolve;
      });
      const result = navigateAfterEntryDelete({
        apollo: { query: () => pending.then(query) },
        router,
        toast,
        variables,
        format,
      });
      await router.push('/other');
      release();
      await result;
      expect(router.currentRoute.path).toBe('/other');
      expect(toast.show).not.toHaveBeenCalled();
    });
  });

  it('reports a failed parent read to Sentry', async () => {
    await navigateAfterEntryDelete({
      apollo: { query: () => Promise.reject(error) },
      router,
      toast,
      variables,
      format: 'NPM',
    });
    expect(Sentry.captureException).toHaveBeenCalledWith(error);
  });
});
