import { GlLink } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import WikiPagesListEntry from '~/wikis/components/wiki_pages_list_entry.vue';

describe('WikiPagesListEntry', () => {
  let wrapper;

  const createPage = ({ slug, title = slug, children = [] }) => ({
    slug,
    title,
    path: `/group/project/-/wikis/${slug}`,
    children,
  });

  const createComponent = (page) => {
    wrapper = mountExtended(WikiPagesListEntry, { propsData: { page } });
  };

  const findLinks = () => wrapper.findAllComponents(GlLink);

  describe('for a page', () => {
    beforeEach(() => {
      createComponent(createPage({ slug: 'docs/setup', title: 'setup' }));
    });

    it('renders a link to the page with its title', () => {
      const link = wrapper.findByTestId('wiki-page-link');

      expect(link.text()).toBe('setup');
      expect(link.attributes()).toMatchObject({
        href: '/group/project/-/wikis/docs/setup',
        'data-qa-page-name': 'docs/setup',
      });
    });

    it('does not render a nested list', () => {
      expect(wrapper.find('ul').exists()).toBe(false);
    });
  });

  describe('for the home page', () => {
    beforeEach(() => {
      createComponent(createPage({ slug: 'home' }));
    });

    it('renders the translated title', () => {
      expect(wrapper.findByTestId('wiki-page-link').text()).toBe('Home');
    });
  });

  describe('for a directory', () => {
    beforeEach(() => {
      createComponent(
        createPage({
          slug: 'docs',
          children: [
            createPage({ slug: 'docs/install', title: 'install' }),
            createPage({
              slug: 'docs/upgrade',
              title: 'upgrade',
              children: [createPage({ slug: 'docs/upgrade/v1', title: 'v1' })],
            }),
          ],
        }),
      );
    });

    it('renders a link to the directory', () => {
      const link = wrapper.findAllByTestId('wiki-dir-page-link').at(0);

      expect(link.text()).toBe('docs');
      expect(link.attributes()).toMatchObject({
        href: '/group/project/-/wikis/docs',
        'data-qa-page-name': 'docs',
      });
    });

    it('renders the nested pages in order', () => {
      expect(findLinks().wrappers.map((link) => link.text())).toEqual([
        'docs',
        'install',
        'upgrade',
        'v1',
      ]);
    });
  });
});
