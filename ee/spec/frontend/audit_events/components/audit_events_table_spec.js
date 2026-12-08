import { GlKeysetPagination, GlTable } from '@gitlab/ui';
import { mount } from '@vue/test-utils';

import { nextTick } from 'vue';
import EmptyResult from '~/vue_shared/components/empty_result.vue';
import AuditEventsTable from 'ee/audit_events/components/audit_events_table.vue';
import AuditEventDetailsDrawer from 'ee/audit_events/components/audit_event_details_drawer.vue';
import setWindowLocation from 'helpers/set_window_location_helper';
import { visitUrl } from '~/lib/utils/url_utility';
import createEvents from '../mock_data';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

const EVENTS = createEvents().map((event, index) => ({
  ...event,
  details: { custom_message: `Test message ${index}`, target_id: index },
}));

describe('AuditEventsTable component', () => {
  let wrapper;

  const createComponent = (props = {}, mountOptions = {}) => {
    return mount(AuditEventsTable, {
      propsData: {
        events: EVENTS,
        isLastPage: false,
        ...props,
      },
      ...mountOptions,
    });
  };

  const getCell = (trIdx, tdIdx) => {
    return wrapper.findComponent(GlTable).findAll('tr').at(trIdx).findAll('td').at(tdIdx);
  };

  beforeEach(() => {
    setWindowLocation('https://localhost');

    wrapper = createComponent();
  });

  describe('Empty behaviour', () => {
    it('should show the empty state if there is no data', async () => {
      wrapper.setProps({ events: [] });
      await nextTick();
      expect(wrapper.findComponent(EmptyResult).exists()).toBe(true);
    });
  });

  describe('Table behaviour', () => {
    it('should show', () => {
      expect(getCell(1, 0).text()).toBe('User');
    });

    it('applies a fixed table layout so long cell content cannot expand the table width', () => {
      expect(wrapper.findComponent(GlTable).find('table').classes()).toContain(
        'gl-table-layout-fixed',
      );
    });

    it('marks only the date cell as the row header', () => {
      const rowHeaders = wrapper.findComponent(GlTable).findAll('tbody tr').at(0).findAll('th');

      expect(rowHeaders).toHaveLength(1);
      expect(rowHeaders.at(0).attributes('scope')).toBe('row');
      expect(rowHeaders.at(0).attributes('data-label')).toBe('Date');
    });

    it.each`
      removed  | name                | expected
      ${false} | ${'(System)'}       | ${'(System)'}
      ${true}  | ${'A deleted user'} | ${'A deleted user (removed)'}
    `(
      'renders an author without a url as "$expected" when removed=$removed',
      ({ removed, name, expected }) => {
        wrapper = createComponent({
          events: [{ ...EVENTS[0], author: { name, url: null, removed } }],
        });

        expect(getCell(1, 0).text()).toBe(expected);
      },
    );
  });

  describe('Pagination behaviour', () => {
    it('should show', () => {
      expect(wrapper.findComponent(GlKeysetPagination).exists()).toBe(true);
    });

    it('should hide if there is no data', async () => {
      wrapper.setProps({ events: [] });
      await nextTick();
      expect(wrapper.findComponent(GlKeysetPagination).exists()).toBe(false);
    });

    it('should not have a previous page if the page is 1', () => {
      setWindowLocation('?page=1');
      wrapper = createComponent();

      expect(wrapper.findComponent(GlKeysetPagination).props().hasPreviousPage).toBe(false);
    });

    it('should have a previous page if the page is 2', () => {
      setWindowLocation('?page=2');
      wrapper = createComponent();

      expect(wrapper.findComponent(GlKeysetPagination).props().hasPreviousPage).toBe(true);
    });

    it('should not have a next page if isLastPage is true', async () => {
      wrapper.setProps({ isLastPage: true });
      await nextTick();
      expect(wrapper.findComponent(GlKeysetPagination).props().hasNextPage).toBe(false);
    });

    it('should have a next page if the page is 1', () => {
      setWindowLocation('?page=1');
      wrapper = createComponent();

      expect(wrapper.findComponent(GlKeysetPagination).props().hasNextPage).toBe(true);
    });

    describe('navigation', () => {
      it('should call visitUrl with correct page when prev is emitted', () => {
        setWindowLocation('?page=2');
        wrapper = createComponent();

        wrapper.findComponent(GlKeysetPagination).vm.$emit('prev');

        expect(visitUrl).toHaveBeenCalledWith('https://localhost/?page=1');
      });

      it('should call visitUrl with correct page when next is emitted', () => {
        setWindowLocation('?page=1');
        wrapper = createComponent();

        wrapper.findComponent(GlKeysetPagination).vm.$emit('next');

        expect(visitUrl).toHaveBeenCalledWith('https://localhost/?page=2');
      });
    });
  });

  describe('Drawer behaviour', () => {
    const findDrawer = () => wrapper.findComponent(AuditEventDetailsDrawer);
    const findTable = () => wrapper.findComponent(GlTable);

    describe('when showDetailsDrawer is false', () => {
      beforeEach(() => {
        wrapper = createComponent({ showDetailsDrawer: false });
      });

      it('does not render the details drawer', () => {
        expect(findDrawer().exists()).toBe(false);
      });

      it('does not open drawer when row is clicked', async () => {
        findTable().vm.$emit('row-clicked', EVENTS[0]);
        await nextTick();

        expect(findDrawer().exists()).toBe(false);
      });

      it('does not describe rows as showing event details', () => {
        expect(findTable().find('tbody tr').attributes('aria-describedby')).toBeUndefined();
      });

      it('does not make rows focusable', () => {
        expect(findTable().find('tbody tr').attributes('tabindex')).toBeUndefined();
      });
    });

    describe('when showDetailsDrawer is true', () => {
      beforeEach(() => {
        wrapper = createComponent({ showDetailsDrawer: true });
      });

      it('renders the details drawer', () => {
        expect(findDrawer().exists()).toBe(true);
      });

      it('drawer is closed by default', () => {
        expect(findDrawer().props('open')).toBe(false);
      });

      it('drawer has no selected event by default', () => {
        expect(findDrawer().props('event')).toBeNull();
      });

      describe('when a row is clicked', () => {
        beforeEach(async () => {
          findTable().vm.$emit('row-clicked', EVENTS[0]);
          await nextTick();
        });

        it('opens the drawer', () => {
          expect(findDrawer().props('open')).toBe(true);
        });

        it('passes the clicked event to the drawer', () => {
          expect(findDrawer().props('event')).toEqual(EVENTS[0]);
        });
      });

      describe('when drawer emits close', () => {
        beforeEach(async () => {
          findTable().vm.$emit('row-clicked', EVENTS[0]);
          await nextTick();
          findDrawer().vm.$emit('close');
          await nextTick();
        });

        it('closes the drawer', () => {
          expect(findDrawer().props('open')).toBe(false);
        });

        it('clears the selected event', () => {
          expect(findDrawer().props('event')).toBeNull();
        });
      });

      describe('row semantics', () => {
        const findBodyRows = () => findTable().findAll('tbody tr');

        it('keeps body rows as table rows', () => {
          expect(findBodyRows().wrappers.map((row) => row.attributes('role'))).toEqual(
            EVENTS.map(() => 'row'),
          );
        });

        it('describes each row as showing the event details', () => {
          const hintIds = findBodyRows().wrappers.map((row) => row.attributes('aria-describedby'));

          expect(new Set(hintIds).size).toBe(1);
          expect(wrapper.find(`#${hintIds[0]}`).text()).toBe('Show event details');
        });

        it('opens the drawer when text inside a cell is clicked', async () => {
          await getCell(1, 2).find('span').trigger('click');

          expect(findDrawer().props('open')).toBe(true);
          expect(findDrawer().props('event')).toEqual(EVENTS[0]);
        });

        it('makes each row focusable', () => {
          expect(findBodyRows().wrappers.map((row) => row.attributes('tabindex'))).toEqual(
            EVENTS.map(() => '0'),
          );
        });

        it.each(['enter', 'space'])(
          'opens the drawer when %s is pressed on a focused row',
          async (key) => {
            wrapper = createComponent({ showDetailsDrawer: true }, { attachTo: document.body });
            const row = findBodyRows().at(1);
            row.element.focus();
            await row.trigger(`keydown.${key}`);

            expect(findDrawer().props('open')).toBe(true);
            expect(findDrawer().props('event')).toEqual(EVENTS[1]);
          },
        );
      });
    });
  });
});
