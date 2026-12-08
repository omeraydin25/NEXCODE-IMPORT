import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective } from 'helpers/vue_mock_directive';
import { stubComponent } from 'helpers/stub_component';
import WikiPagesApp from '~/wikis/components/wiki_pages_app.vue';
import WikiMoreDropdown from '~/wikis/components/wiki_more_dropdown.vue';
import WikiPagesList from '~/wikis/components/wiki_pages_list.vue';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';

describe('WikiPagesApp', () => {
  let wrapper;

  const createComponent = ({ canCreate = true, sortDirection = 'asc' } = {}) => {
    wrapper = shallowMountExtended(WikiPagesApp, {
      provide: {
        canCreate,
        newPageUrl: '/group/project/-/wikis/new-page?view=create',
        pagesUrl: '/group/project/-/wikis/pages',
        sortDirection,
      },
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      stubs: {
        WikiPagesList: stubComponent(WikiPagesList, {
          template: '<div><slot name="actions"></slot></div>',
        }),
        PanelActionsPortal: { template: '<div><slot></slot></div>' },
      },
    });
  };

  const findSortButton = () => wrapper.findComponentByTestId('wiki-pages-sort-button');
  const findNewPageButton = () => wrapper.findByTestId('wiki-new-page-button');
  const findPanelActions = () => wrapper.findComponent(PanelActionsPortal);
  const findList = () => wrapper.findComponent(WikiPagesList);

  describe('default', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the sort button in the list actions', () => {
      expect(findList().findComponent(GlButton).props('icon')).toBe('sort-lowest');
    });

    it('renders the sort button to sort in descending order', () => {
      expect(findSortButton().props('icon')).toBe('sort-lowest');
      expect(findSortButton().attributes()).toMatchObject({
        href: '/group/project/-/wikis/pages?direction=desc',
        title: 'Sort direction: Ascending',
        'aria-label': 'Sort direction: Ascending',
      });
    });

    it('renders the New page button in the panel actions', () => {
      const button = findPanelActions().findComponent(GlButton);

      expect(button.text()).toBe('New page');
      expect(button.props()).toMatchObject({ variant: 'confirm', size: 'small' });
      expect(button.attributes('href')).toBe('/group/project/-/wikis/new-page?view=create');
    });

    it('renders the more actions dropdown in the panel actions', () => {
      expect(findPanelActions().findComponent(WikiMoreDropdown).exists()).toBe(true);
    });

    it('renders the pages list', () => {
      expect(findList().props()).toEqual({
        heading: 'Wiki pages',
        filter: 'PAGES',
        sortDirection: 'asc',
      });
    });
  });

  describe('when sorted in descending order', () => {
    beforeEach(() => {
      createComponent({ sortDirection: 'desc' });
    });

    it('renders the sort button to sort in ascending order', () => {
      expect(findSortButton().props('icon')).toBe('sort-highest');
      expect(findSortButton().attributes()).toMatchObject({
        href: '/group/project/-/wikis/pages?direction=asc',
        title: 'Sort direction: Descending',
      });
    });

    it('passes the sort direction to the list', () => {
      expect(findList().props('sortDirection')).toBe('desc');
    });
  });

  describe('when the user cannot create pages', () => {
    beforeEach(() => {
      createComponent({ canCreate: false });
    });

    it('does not render the New page button', () => {
      expect(findNewPageButton().exists()).toBe(false);
    });
  });
});
