import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import { stubComponent } from 'helpers/stub_component';
import { scrollUp } from '~/lib/utils/scroll_utils';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import IndexLayout from '~/vue_shared/components/index_layout.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';
import WikiHistoryApp from '~/wikis/components/wiki_history_app.vue';
import WikiHistoryTable from '~/wikis/components/wiki_history_table.vue';
import WikiMoreDropdown from '~/wikis/components/wiki_more_dropdown.vue';
import wikiPageHistoryQuery from '~/wikis/graphql/wiki_page_history.query.graphql';

jest.mock('~/lib/utils/scroll_utils');

Vue.use(VueApollo);

const createVersion = (sha) => ({
  __typename: 'WikiPageVersion',
  sha,
  authorName: 'Ada Lovelace',
  message: `Commit ${sha}`,
  authoredDate: '2026-11-30T10:00:00Z',
});

const createResponse = ({ nodes, count = 21, hasNextPage = false, endCursor = null }) => ({
  data: {
    wikiPage: {
      __typename: 'WikiPage',
      id: 'gid://gitlab/WikiPage::Meta/1',
      versions: {
        __typename: 'WikiPageVersionConnection',
        count,
        nodes,
        pageInfo: { __typename: 'PageInfo', hasNextPage, endCursor },
      },
    },
  },
});

const firstPageResponse = createResponse({
  nodes: [createVersion('aaa'), createVersion('bbb')],
  hasNextPage: true,
  endCursor: 'MjA=',
});

const secondPageResponse = createResponse({ nodes: [createVersion('ccc')] });

describe('WikiHistoryApp', () => {
  let wrapper;
  let queryHandler;
  let resolveQuery;
  let rejectQuery;

  const createComponent = ({ attachTo } = {}) => {
    queryHandler = jest
      .fn()
      .mockImplementation(({ after }) => (after ? secondPageResponse : firstPageResponse));

    const mockApollo = createControlledMockApollo([[wikiPageHistoryQuery, queryHandler]]);
    ({ resolveQuery, rejectQuery } = mockApollo);

    wrapper = shallowMountExtended(WikiHistoryApp, {
      apolloProvider: mockApollo.apolloProvider,
      provide: {
        queryVariables: { slug: 'docs/setup', projectId: 'gid://gitlab/Project/7' },
      },
      stubs: {
        GlAlert,
        CrudComponent,
        IndexLayout,
        PageHeading,
        PanelActionsPortal: { template: '<div><slot></slot></div>' },
        WikiHistoryTable: stubComponent(WikiHistoryTable, {
          template: '<div tabindex="-1"></div>',
          methods: {
            focus() {
              this.$el.focus();
            },
          },
        }),
      },
      attachTo,
    });
  };

  const findLayout = () => wrapper.findComponent(IndexLayout);
  const findCrud = () => wrapper.findComponent(CrudComponent);
  const findTable = () => wrapper.findComponent(WikiHistoryTable);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const versionShas = () =>
    findTable()
      .props('versions')
      .map(({ sha }) => sha);
  const findStatus = () => wrapper.findByTestId('wiki-history-status');
  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const isPointerGuarded = () => wrapper.classes().includes('gl-pointer-events-none');

  const goToNextPage = async () => {
    findPagination().vm.$emit('next');
    await nextTick();
  };

  it('renders the more actions dropdown in the panel actions', () => {
    createComponent();

    expect(wrapper.findComponent(PanelActionsPortal).findComponent(WikiMoreDropdown).exists()).toBe(
      true,
    );
  });

  describe('while loading', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the layout in its loading state', () => {
      expect(findLayout().props()).toMatchObject({ heading: 'History', loading: true });
      expect(findCrud().exists()).toBe(false);
    });

    it('queries the first page of versions', () => {
      expect(queryHandler).toHaveBeenCalledWith({
        slug: 'docs/setup',
        projectId: 'gid://gitlab/Project/7',
        first: 20,
        after: null,
      });
    });
  });

  describe('when the query succeeds', () => {
    beforeEach(async () => {
      createComponent();
      await resolveQuery(wikiPageHistoryQuery);
    });

    it('ends the loading state of the layout', () => {
      expect(findLayout().props('loading')).toBe(false);
    });

    it('renders the Versions card with the total count', () => {
      expect(findCrud().props()).toMatchObject({ title: 'Versions', icon: 'history', count: 21 });
    });

    it('renders the versions from the first row', () => {
      expect(findTable().props()).toEqual({
        versions: firstPageResponse.data.wikiPage.versions.nodes,
        totalCount: 21,
        offset: 0,
      });
    });

    it('renders enabled pagination without a previous page', () => {
      expect(findPagination().props()).toMatchObject({
        hasPreviousPage: false,
        hasNextPage: true,
        disabled: false,
      });
    });

    it('does not announce a page', () => {
      expect(findStatus().attributes('role')).toBe('status');
      expect(findStatus().text()).toBe('');
    });

    it('does not show a loading icon or guard the pointer', () => {
      expect(findLoadingIcon().exists()).toBe(false);
      expect(isPointerGuarded()).toBe(false);
    });

    describe('while the next page is loading', () => {
      beforeEach(async () => {
        await goToNextPage();
      });

      it('keeps the current page, its numbering and the scroll position', () => {
        expect(findLayout().props('loading')).toBe(false);
        expect(versionShas()).toEqual(['aaa', 'bbb']);
        expect(findTable().props('offset')).toBe(0);
        expect(scrollUp).not.toHaveBeenCalled();
      });

      it('disables the pagination and shows a loading icon', () => {
        expect(findPagination().props('disabled')).toBe(true);
        expect(findLoadingIcon().props('label')).toBe('Loading versions');
      });

      it('ignores further next clicks', async () => {
        await goToNextPage();

        expect(queryHandler).toHaveBeenCalledTimes(2);
        expect(scrollUp).not.toHaveBeenCalled();
      });
    });

    describe('when going to the next page', () => {
      beforeEach(async () => {
        await goToNextPage();
        await resolveQuery(wikiPageHistoryQuery);
      });

      it('queries with the end cursor', () => {
        expect(queryHandler).toHaveBeenLastCalledWith(expect.objectContaining({ after: 'MjA=' }));
      });

      it('scrolls to the top once', () => {
        expect(scrollUp).toHaveBeenCalledTimes(1);
        expect(scrollUp).toHaveBeenCalledWith(wrapper.element);
      });

      it('announces the versions on the page', () => {
        expect(findStatus().text()).toBe('Showing version 1 of 21');
      });

      it('renders the next page with the row offset and enabled pagination', () => {
        expect(versionShas()).toEqual(['ccc']);
        expect(findTable().props('offset')).toBe(20);
        expect(findPagination().props()).toMatchObject({
          hasPreviousPage: true,
          hasNextPage: false,
          disabled: false,
        });
        expect(findLoadingIcon().exists()).toBe(false);
      });

      it('ignores pointer clicks for a short time', async () => {
        expect(isPointerGuarded()).toBe(true);

        jest.advanceTimersByTime(300);
        await nextTick();

        expect(isPointerGuarded()).toBe(false);
      });

      it('clears the pointer guard timer when unmounted', () => {
        const timerCount = jest.getTimerCount();

        wrapper.destroy();

        expect(jest.getTimerCount()).toBe(timerCount - 1);
      });

      describe('when going back to the cached previous page', () => {
        beforeEach(async () => {
          jest.advanceTimersByTime(300);
          findPagination().vm.$emit('prev');
          await nextTick();
        });

        it('ignores pointer clicks for a short time', () => {
          expect(queryHandler).toHaveBeenCalledTimes(2);
          expect(isPointerGuarded()).toBe(true);
        });

        it('renders the first page again', () => {
          expect(versionShas()).toEqual(['aaa', 'bbb']);
          expect(findTable().props('offset')).toBe(0);
          expect(findPagination().props('hasPreviousPage')).toBe(false);
        });

        it('announces the versions on the page', () => {
          expect(findStatus().text()).toBe('Showing versions 21 to 20 of 21');
        });
      });
    });
  });

  describe('when the next page loads', () => {
    beforeEach(async () => {
      createComponent({ attachTo: document.body });
      await resolveQuery(wikiPageHistoryQuery);
      await goToNextPage();
      await resolveQuery(wikiPageHistoryQuery);
      await nextTick();
    });

    it('moves focus to the table', () => {
      expect(document.activeElement).toBe(findTable().element);
    });
  });

  describe('when the next page fails to load', () => {
    beforeEach(async () => {
      createComponent({ attachTo: document.body });
      await resolveQuery(wikiPageHistoryQuery);
      await goToNextPage();
      await rejectQuery(wikiPageHistoryQuery, new Error('Network error'));
    });

    it('shows an error alert in the layout alerts and keeps the current page', () => {
      expect(wrapper.findByTestId('base-layout-alerts').findComponent(GlAlert).text()).toContain(
        'Could not load the page history.',
      );
      expect(versionShas()).toEqual(['aaa', 'bbb']);
    });

    it('keeps the enabled pagination of the current page', () => {
      expect(findPagination().props()).toMatchObject({
        hasPreviousPage: false,
        hasNextPage: true,
        disabled: false,
      });
    });

    it('scrolls to the top and moves focus to the alert', async () => {
      await nextTick();

      expect(scrollUp).toHaveBeenCalledTimes(1);
      expect(document.activeElement).toBe(findAlert().element);
    });

    it('ignores pointer clicks for a short time', () => {
      expect(isPointerGuarded()).toBe(true);
    });

    describe.each`
      action          | trigger
      ${'Try again'}  | ${() => findAlert().vm.$emit('primaryAction')}
      ${'Next again'} | ${() => findPagination().vm.$emit('next')}
    `('when selecting $action', ({ trigger }) => {
      beforeEach(async () => {
        trigger();
        await nextTick();
      });

      it('disables the pagination without scrolling again', () => {
        expect(findPagination().props('disabled')).toBe(true);
        expect(scrollUp).toHaveBeenCalledTimes(1);
      });

      describe('when the page loads', () => {
        beforeEach(async () => {
          await resolveQuery(wikiPageHistoryQuery);
          await nextTick();
        });

        it('loads the same page again and hides the alert', () => {
          expect(queryHandler).toHaveBeenLastCalledWith(expect.objectContaining({ after: 'MjA=' }));
          expect(findAlert().exists()).toBe(false);
          expect(versionShas()).toEqual(['ccc']);
          expect(findPagination().props('hasPreviousPage')).toBe(true);
        });

        it('scrolls to the top again', () => {
          expect(scrollUp).toHaveBeenCalledTimes(2);
        });

        it('moves focus to the table', () => {
          expect(document.activeElement).toBe(findTable().element);
        });
      });
    });
  });

  describe('when there is only one version', () => {
    beforeEach(async () => {
      createComponent();
      await resolveQuery(
        wikiPageHistoryQuery,
        createResponse({ nodes: [createVersion('aaa')], count: 1 }),
      );
    });

    it('renders the version without pagination', () => {
      expect(findCrud().props('count')).toBe(1);
      expect(versionShas()).toEqual(['aaa']);
      expect(findPagination().exists()).toBe(false);
    });
  });

  describe('when the first page fails to load', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException');
      createComponent();
      await rejectQuery(wikiPageHistoryQuery, error);
    });

    it('shows the error alert without the Versions card', () => {
      expect(findAlert().exists()).toBe(true);
      expect(findCrud().exists()).toBe(false);
      expect(findLayout().props('loading')).toBe(false);
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });

    describe('when selecting Try again', () => {
      beforeEach(async () => {
        findAlert().vm.$emit('primaryAction');
        await nextTick();
        await resolveQuery(wikiPageHistoryQuery);
      });

      it('loads the first page', () => {
        expect(findAlert().exists()).toBe(false);
        expect(versionShas()).toEqual(['aaa', 'bbb']);
      });
    });
  });
});
