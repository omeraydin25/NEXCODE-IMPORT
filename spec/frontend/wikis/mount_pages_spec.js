import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { mountWikiPages } from '~/wikis/mount_pages';
import WikiPagesApp from '~/wikis/components/wiki_pages_app.vue';
import projectWikiPagesQuery from '~/wikis/graphql/wiki_pages.query.graphql';

jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({ initVueApp: jest.fn(() => 'app') }));

describe('mountWikiPages', () => {
  const createMountPoint = () => {
    const el = document.createElement('div');
    el.id = 'js-vue-wiki-pages';
    Object.assign(el.dataset, {
      containerFullPath: 'group/project',
      wikiBasePath: '/group/project/-/wikis',
      pagesUrl: '/group/project/-/wikis/pages',
      newPageUrl: '/group/project/-/wikis/new-page?view=create',
      templatesUrl: '/group/project/-/wikis/templates',
      cloneSshUrl: 'ssh://clone',
      cloneHttpUrl: 'http://clone',
      sortDirection: 'desc',
      canCreate: 'true',
    });
    document.body.appendChild(el);

    return el;
  };

  afterEach(() => {
    document.body.innerHTML = '';
  });

  describe('without a mount point', () => {
    it('does not mount the app', () => {
      expect(mountWikiPages()).toBe(false);
      expect(initVueApp).not.toHaveBeenCalled();
    });
  });

  describe('with a mount point', () => {
    let el;

    beforeEach(() => {
      el = createMountPoint();
    });

    it('mounts the app with the project query by default', () => {
      expect(mountWikiPages()).toBe('app');
      expect(initVueApp).toHaveBeenCalledWith(
        expect.objectContaining({
          el,
          name: 'WikiPagesRoot',
          component: WikiPagesApp,
          provide: {
            wikiPagesQuery: projectWikiPagesQuery,
            containerFullPath: 'group/project',
            wikiBasePath: '/group/project/-/wikis',
            pagesUrl: '/group/project/-/wikis/pages',
            newPageUrl: '/group/project/-/wikis/new-page?view=create',
            templatesUrl: '/group/project/-/wikis/templates',
            cloneSshUrl: 'ssh://clone',
            cloneHttpUrl: 'http://clone',
            sortDirection: 'desc',
            canCreate: true,
          },
        }),
      );
    });

    it('mounts the app with the given query', () => {
      const wikiPagesQuery = { kind: 'Document', definitions: [] };

      mountWikiPages({ wikiPagesQuery });

      expect(initVueApp).toHaveBeenCalledWith(
        expect.objectContaining({
          provide: expect.objectContaining({ wikiPagesQuery }),
        }),
      );
    });
  });
});
