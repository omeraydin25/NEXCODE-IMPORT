import { GlTableLite } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import WikiHistoryTable from '~/wikis/components/wiki_history_table.vue';

const versions = [
  {
    sha: 'abc123',
    authorName: 'Ada Lovelace',
    message: 'Update setup steps',
    authoredDate: '2026-11-30T10:00:00Z',
  },
  {
    sha: 'def456',
    authorName: 'Grace Hopper',
    message: 'Create setup page',
    authoredDate: '2026-11-29T10:00:00Z',
  },
];

describe('WikiHistoryTable', () => {
  let wrapper;

  const createComponent = ({ offset = 0, attachTo } = {}) => {
    wrapper = mountExtended(WikiHistoryTable, {
      attachTo,
      propsData: { versions, totalCount: 25, offset },
      provide: {
        pagePath: '/group/project/-/wikis/docs/setup',
        diffPath: '/group/project/-/wikis/docs/setup/diff',
      },
    });
  };

  const findTable = () => wrapper.findComponent(GlTableLite);
  const findRows = () => wrapper.findAll('tbody tr');
  const findVersionLinks = () => wrapper.findAllByTestId('wiki-history-version-link');
  const findDiffLinks = () => wrapper.findAllByTestId('wiki-history-diff-link');

  describe('on the first page', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a stacked table with the HAML table classes', () => {
      expect(wrapper.findByTestId('wiki-history-table').exists()).toBe(true);
      expect(findTable().find('table').classes()).toEqual(
        expect.arrayContaining(['gl-table', 'b-table-stacked-sm', 'wiki-history']),
      );
    });

    it('names the table for assistive technology', () => {
      expect(findTable().find('table').attributes()).toMatchObject({
        'aria-label': 'Versions',
        tabindex: '-1',
      });
    });

    it('renders the column headings', () => {
      expect(wrapper.findAll('th').wrappers.map((th) => th.text())).toEqual([
        'Version',
        'Author',
        'Diff',
        'Last updated',
      ]);
    });

    it('labels the cells for the stacked layout', () => {
      expect(
        findRows()
          .at(0)
          .findAll('td')
          .wrappers.map((td) => td.attributes('data-label')),
      ).toEqual(['Version', 'Author', 'Diff', 'Last updated']);
    });

    it('numbers the versions down from the total count', () => {
      expect(findVersionLinks().wrappers.map((link) => link.text())).toEqual(['v25', 'v24']);
    });

    it('links each version to the page at that version', () => {
      expect(findVersionLinks().at(0).attributes('href')).toBe(
        '/group/project/-/wikis/docs/setup?version_id=abc123&version_number=25',
      );
    });

    it('renders the author', () => {
      expect(findRows().at(1).findAll('td').at(1).text()).toBe('Grace Hopper');
    });

    it('links the commit message to the server-rendered diff', () => {
      expect(findDiffLinks().at(0).text()).toBe('Update setup steps');
      expect(findDiffLinks().at(0).attributes()).toMatchObject({
        href: '/group/project/-/wikis/docs/setup/diff?version_id=abc123',
        title: 'Update setup steps',
      });
    });

    it('renders when each version was authored', () => {
      expect(
        wrapper.findAllComponents(TimeAgoTooltip).wrappers.map((time) => time.props('time')),
      ).toEqual(['2026-11-30T10:00:00Z', '2026-11-29T10:00:00Z']);
    });
  });

  describe('focus', () => {
    beforeEach(() => {
      createComponent({ attachTo: document.body });
      wrapper.vm.focus();
    });

    it('moves focus to the table', () => {
      expect(document.activeElement).toBe(findTable().find('table').element);
    });
  });

  describe('on a later page', () => {
    beforeEach(() => {
      createComponent({ offset: 20 });
    });

    it('numbers the versions from the offset', () => {
      expect(findVersionLinks().wrappers.map((link) => link.text())).toEqual(['v5', 'v4']);
    });
  });
});
