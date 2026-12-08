import { nextTick } from 'vue';
import { GlDrawer, GlSkeletonLoader } from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import axios from '~/lib/utils/axios_utils';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import {
  HTTP_STATUS_INTERNAL_SERVER_ERROR,
  HTTP_STATUS_OK,
  HTTP_STATUS_UNAUTHORIZED,
} from '~/lib/utils/http_status';
import ActiveSessionHistoryDrawer from '~/admin/database_diagnostics/components/active_session_history_drawer.vue';
import ActiveSessionHistoryQueries from '~/admin/database_diagnostics/components/active_session_history_queries.vue';
import { activeSessionHistoryQueries } from '../mock_data';

const at = (time) => new Date(`2026-10-15T${time}:00Z`).getTime();

describe('ActiveSessionHistoryDrawer component', () => {
  let wrapper;
  let mockAxios;

  const queriesUrl = '/admin/database_diagnostics/active_session_history_queries.json';
  const selection = { waitEventType: 'Lock', from: at('09:10'), to: at('09:15'), isBusiest: true };
  const response = {
    installed: true,
    queries_available: true,
    queries: activeSessionHistoryQueries,
  };

  const findDrawer = () => wrapper.findComponent(GlDrawer);
  const findQueries = () => wrapper.findComponent(ActiveSessionHistoryQueries);
  const findErrorAlert = () => wrapper.findByTestId('queries-error-alert');
  const findPrevious = () => wrapper.findByRole('button', { name: 'Previous 5 minutes' });
  const findNext = () => wrapper.findByRole('button', { name: 'Next 5 minutes' });

  const createComponent = async ({ props = {}, attachTo } = {}) => {
    wrapper = mountExtended(ActiveSessionHistoryDrawer, {
      propsData: { selection, hasPrevious: true, hasNext: true, ...props },
      attachTo,
    });
    await waitForPromises();
  };
  const requestedTypes = () => mockAxios.history.get.map(({ params }) => params.wait_event_type);
  const selectMinutes = async (changes) => {
    await wrapper.setProps({ selection: { ...selection, ...changes } });
  };

  beforeEach(() => {
    mockAxios = new MockAdapter(axios);
  });

  afterEach(() => {
    mockAxios.restore();
  });

  describe('without a selection', () => {
    beforeEach(async () => {
      await createComponent({ props: { selection: null } });
    });

    it('is closed and reads nothing', () => {
      expect(findDrawer().props('open')).toBe(false);
      expect(mockAxios.history.get).toHaveLength(0);
    });
  });

  describe('when the queries load', () => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
      await createComponent();
    });

    it('opens and reads the queries behind the wait event type in the selected minutes', () => {
      expect(findDrawer().props('open')).toBe(true);
      expect(mockAxios.history.get.map(({ params }) => params)).toEqual([
        {
          wait_event_type: 'Lock',
          from: '2026-10-15T09:10:00.000Z',
          to: '2026-10-15T09:15:00.000Z',
        },
      ]);
    });

    it('names the wait event type and the minutes, and how they were picked', () => {
      expect(wrapper.findByTestId('drawer-title').text()).toBe('Queries behind Lock');
      expect(wrapper.findByTestId('drawer-time-range').text().replace(/\s+/g, ' ')).toBe(
        'Oct 15, 2026, 9:10 – 9:15 AM',
      );
      expect(wrapper.findByTestId('drawer-time-caption').text()).toBe(
        'When Lock was highest in the time range you chose.',
      );
    });

    it('keeps its header in view while the queries scroll', () => {
      expect(findDrawer().props('headerSticky')).toBe(true);
    });

    it('is named by its title', () => {
      const title = wrapper.findByTestId('drawer-title');

      expect(title.attributes('id')).toBeDefined();
      expect(findDrawer().attributes('aria-labelledby')).toBe(title.attributes('id'));
    });

    it('lists the queries in a layout that fits the drawer', () => {
      expect(findQueries().props()).toMatchObject({
        queries: activeSessionHistoryQueries,
        list: true,
      });
    });

    it('closes from the drawer', () => {
      findDrawer().vm.$emit('close');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });
  });

  describe('when the minutes are not the busiest of the time range', () => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
      await createComponent({ props: { selection: { ...selection, isBusiest: false } } });
    });

    it('says that they were selected', () => {
      expect(wrapper.findByTestId('drawer-time-caption').text()).toBe('The time you selected.');
    });
  });

  describe('while the queries load', () => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).reply(() => new Promise(() => {}));
      await createComponent();
    });

    it('shows a skeleton loader instead of queries', () => {
      expect(wrapper.findComponent(GlSkeletonLoader).exists()).toBe(true);
      expect(findQueries().exists()).toBe(false);
    });
  });

  describe.each`
    description                             | body                                                      | testId                   | text
    ${'raw samples are no longer kept'}     | ${{ ...response, queries_available: false, queries: [] }} | ${'queries-unavailable'} | ${'The raw samples for these minutes are no longer kept, so their queries cannot be shown.'}
    ${'the wait event type has no queries'} | ${{ ...response, queries: [] }}                           | ${'no-queries'}          | ${'No queries for this wait event type in these minutes.'}
  `('when $description', ({ body, testId, text }) => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, body);
      await createComponent();
    });

    it('says so instead of listing queries', () => {
      expect(wrapper.findByTestId(testId).text()).toBe(text);
      expect(findQueries().exists()).toBe(false);
    });
  });

  describe('when admin mode is inactive', () => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).replyOnce(HTTP_STATUS_UNAUTHORIZED, {
        message: 'Admin mode is inactive. Please re-authenticate.',
      });
      await createComponent();
    });

    it('says so', () => {
      expect(findErrorAlert().text()).toContain('Admin mode is inactive. Please re-authenticate.');
    });
  });

  describe.each`
    description                                    | reply
    ${'fail to load'}                              | ${[HTTP_STATUS_INTERNAL_SERVER_ERROR]}
    ${'are not JSON, as after admin mode expires'} | ${[HTTP_STATUS_OK, '<!DOCTYPE html><html></html>']}
  `('when the queries $description', ({ reply }) => {
    beforeEach(async () => {
      mockAxios.onGet(queriesUrl).replyOnce(...reply);
      await createComponent();
    });

    it('shows an error that retries', async () => {
      expect(findErrorAlert().text()).toContain('Failed to load the queries. Try again.');

      mockAxios.onGet(queriesUrl).replyOnce(HTTP_STATUS_OK, response);
      findErrorAlert().findByRole('button', { name: 'Retry' }).trigger('click');
      await waitForPromises();

      expect(findQueries().props('queries')).toEqual(activeSessionHistoryQueries);
    });
  });

  describe('reading when other minutes are chosen, with a real debounce timeout', () => {
    beforeEach(() => {
      global.JEST_DEBOUNCE_THROTTLE_TIMEOUT = DEFAULT_DEBOUNCE_AND_THROTTLE_MS;
    });

    afterEach(() => {
      global.JEST_DEBOUNCE_THROTTLE_TIMEOUT = undefined;
    });

    describe('once the first read has finished', () => {
      beforeEach(async () => {
        mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
        await createComponent();
      });

      it('reads once, where quick moves stop', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        await selectMinutes({ waitEventType: 'IPC' });
        await selectMinutes({ waitEventType: 'CPU*' });
        expect(requestedTypes()).toEqual(['Lock']);
        expect(wrapper.findComponent(GlSkeletonLoader).exists()).toBe(true);

        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock', 'CPU*']);
        expect(findQueries().props('queries')).toEqual(activeSessionHistoryQueries);
      });

      it('reads nothing more once closed', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        await wrapper.setProps({ selection: null });
        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock']);
      });

      it('reads nothing more when the tab closes before a move is read', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        wrapper.destroy();
        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock']);
      });
    });

    describe('while the first read is still running', () => {
      let settleFirst;

      beforeEach(async () => {
        mockAxios.onGet(queriesUrl).replyOnce(
          () =>
            new Promise((resolve) => {
              settleFirst = resolve;
            }),
        );
        mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
        await createComponent();
      });

      it('waits for it, then reads only the latest minutes', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();
        expect(requestedTypes()).toEqual(['Lock']);

        settleFirst([HTTP_STATUS_OK, { ...response, queries_available: false, queries: [] }]);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock', 'IO']);
        expect(wrapper.findByTestId('queries-unavailable').exists()).toBe(false);
        expect(findQueries().props('queries')).toEqual(activeSessionHistoryQueries);
      });

      it('drops its result when the minutes changed before it finished, and reads the new ones once', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        settleFirst([HTTP_STATUS_OK, { ...response, queries_available: false, queries: [] }]);
        await waitForPromises();

        expect(wrapper.findByTestId('queries-unavailable').exists()).toBe(false);
        expect(requestedTypes()).toEqual(['Lock', 'IO']);

        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock', 'IO']);
      });

      it('forgets a move that waited for it once closed', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();
        await wrapper.setProps({ selection: null });
        settleFirst([HTTP_STATUS_OK, response]);
        await waitForPromises();

        await selectMinutes({ waitEventType: 'IPC' });
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock', 'IPC']);
      });

      it('starts no read for a waiting move once the tab closes', async () => {
        await selectMinutes({ waitEventType: 'IO' });
        jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
        await waitForPromises();
        wrapper.destroy();
        settleFirst([HTTP_STATUS_OK, response]);
        await waitForPromises();

        expect(requestedTypes()).toEqual(['Lock']);
      });
    });
  });

  describe('moving to other minutes', () => {
    beforeEach(() => {
      mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
    });

    describe('inside the time range', () => {
      beforeEach(async () => {
        await createComponent();
      });

      it('asks for the previous or next 5 minutes', async () => {
        await findPrevious().trigger('click');
        await findNext().trigger('click');

        expect(wrapper.emitted('move')).toEqual([[-1], [1]]);
      });

      it('announces the minutes it shows', () => {
        expect(wrapper.findByTestId('drawer-time-range').attributes('aria-live')).toBe('polite');
      });
    });

    describe('at both ends of the time range', () => {
      beforeEach(async () => {
        await createComponent({ props: { hasPrevious: false, hasNext: false } });
      });

      it('cannot move further', async () => {
        await findPrevious().trigger('click');
        await findNext().trigger('click');

        expect(wrapper.emitted('move')).toBeUndefined();
      });
    });
  });

  describe('focus', () => {
    let trigger;
    const findCloseButton = () => wrapper.findByRole('button', { name: 'Close drawer' });

    beforeEach(async () => {
      trigger = document.createElement('button');
      document.body.appendChild(trigger);
      trigger.focus();

      mockAxios.onGet(queriesUrl).reply(HTTP_STATUS_OK, response);
      await createComponent({ props: { selection: null }, attachTo: document.body });
      await wrapper.setProps({ selection });
      await nextTick();
    });

    afterEach(() => {
      trigger.remove();
    });

    it('moves to the close button when the drawer opens', () => {
      expect(document.activeElement).toBe(findCloseButton().element);
    });

    it('stays on the arrow when other minutes of the same wait event type are shown', async () => {
      const previous = findPrevious().element;
      previous.focus();

      await wrapper.setProps({
        selection: { ...selection, from: at('09:05'), to: at('09:10'), isBusiest: false },
      });
      await waitForPromises();

      expect(document.activeElement).toBe(previous);
    });

    it('moves into the drawer again when another wait event type is chosen from outside it', async () => {
      const otherTrigger = document.createElement('button');
      document.body.appendChild(otherTrigger);
      otherTrigger.focus();

      await selectMinutes({ waitEventType: 'IO' });
      await nextTick();
      expect(document.activeElement).toBe(findCloseButton().element);

      await wrapper.setProps({ selection: null });
      await nextTick();
      expect(document.activeElement).toBe(otherTrigger);
      otherTrigger.remove();
    });

    it('returns to what opened it when the drawer closes', async () => {
      await wrapper.setProps({ selection: null });
      await nextTick();

      expect(document.activeElement).toBe(trigger);
    });
  });
});
