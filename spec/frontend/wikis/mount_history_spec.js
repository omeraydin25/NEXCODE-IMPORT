import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { mountWikiHistory } from '~/wikis/mount_history';
import WikiHistoryApp from '~/wikis/components/wiki_history_app.vue';

jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({ initVueApp: jest.fn(() => 'app') }));

describe('mountWikiHistory', () => {
  const createMountPoint = (containerType) => {
    const el = document.createElement('div');
    el.id = 'js-vue-wiki-history';
    Object.assign(el.dataset, {
      containerId: '7',
      containerType,
      pageSlug: 'docs/setup',
      pagePath: '/group/project/-/wikis/docs/setup',
      diffPath: '/group/project/-/wikis/docs/setup/diff',
      templatesUrl: '/group/project/-/wikis/templates',
      cloneSshUrl: 'ssh://clone',
      cloneHttpUrl: 'http://clone',
    });
    document.body.appendChild(el);

    return el;
  };

  afterEach(() => {
    document.body.innerHTML = '';
  });

  describe('without a mount point', () => {
    it('does not mount the app', () => {
      expect(mountWikiHistory()).toBe(false);
      expect(initVueApp).not.toHaveBeenCalled();
    });
  });

  describe('with a project wiki mount point', () => {
    let el;

    beforeEach(() => {
      el = createMountPoint('project');
    });

    it('mounts the app with the project ID', () => {
      expect(mountWikiHistory()).toBe('app');
      expect(initVueApp).toHaveBeenCalledWith(
        expect.objectContaining({
          el,
          name: 'WikiHistoryRoot',
          component: WikiHistoryApp,
          provide: {
            queryVariables: { slug: 'docs/setup', projectId: 'gid://gitlab/Project/7' },
            pagePath: '/group/project/-/wikis/docs/setup',
            diffPath: '/group/project/-/wikis/docs/setup/diff',
            templatesUrl: '/group/project/-/wikis/templates',
            cloneSshUrl: 'ssh://clone',
            cloneHttpUrl: 'http://clone',
          },
        }),
      );
    });
  });

  describe('with a group wiki mount point', () => {
    beforeEach(() => {
      createMountPoint('group');
    });

    it('mounts the app with the namespace ID', () => {
      mountWikiHistory();

      expect(initVueApp).toHaveBeenCalledWith(
        expect.objectContaining({
          provide: expect.objectContaining({
            queryVariables: { slug: 'docs/setup', namespaceId: 'gid://gitlab/Group/7' },
          }),
        }),
      );
    });
  });
});
