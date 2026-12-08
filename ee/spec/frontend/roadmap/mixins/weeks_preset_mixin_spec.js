import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMount } from '@vue/test-utils';

import createMockApollo from 'helpers/mock_apollo_helper';

import EpicItemTimelineComponent from 'ee/roadmap/components/epic_item_timeline.vue';
import { DATE_RANGES, PRESET_TYPES } from 'ee/roadmap/constants';
import { getTimeframeForRangeType } from 'ee/roadmap/utils/roadmap_utils';

import { mockTimeframeInitialDate, mockEpic } from 'ee_jest/roadmap/mock_data';
import { setLocalSettingsInCache } from '../local_cache_helpers';

Vue.use(VueApollo);

const mockTimeframeWeeks = getTimeframeForRangeType({
  timeframeRangeType: DATE_RANGES.CURRENT_QUARTER,
  presetType: PRESET_TYPES.WEEKS,
  initialDate: mockTimeframeInitialDate,
});

describe('WeeksPresetMixin', () => {
  let wrapper;

  const createComponent = ({
    presetType = PRESET_TYPES.WEEKS,
    timeframe = mockTimeframeWeeks,
    timeframeItem = mockTimeframeWeeks[0],
    epic = mockEpic,
  } = {}) => {
    const apolloProvider = createMockApollo();
    setLocalSettingsInCache(apolloProvider, {
      presetType,
      timeframe,
    });

    return shallowMount(EpicItemTimelineComponent, {
      propsData: {
        timeframeItem,
        epic,
        startDate: epic.startDate,
        endDate: epic.endDate,
      },
      apolloProvider,
    });
  };

  describe('methods', () => {
    describe('hasStartDateForWeek', () => {
      it('returns true when Epic.startDate falls within timeframeItem', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDate: mockTimeframeWeeks[1] },
          timeframeItem: mockTimeframeWeeks[1],
        });

        expect(wrapper.vm.hasStartDateForWeek(mockTimeframeWeeks[1])).toBe(true);
      });

      it('returns false when Epic.startDate does not fall within timeframeItem', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDate: mockTimeframeWeeks[0] },
          timeframeItem: mockTimeframeWeeks[1],
        });

        expect(wrapper.vm.hasStartDateForWeek(mockTimeframeWeeks[1])).toBe(false);
      });
    });

    describe('getLastDayOfWeek', () => {
      it('returns date object set to last day of the week from provided timeframeItem', () => {
        wrapper = createComponent();
        const lastDayOfWeek = wrapper.vm.getLastDayOfWeek(mockTimeframeWeeks[0]);

        expect(lastDayOfWeek.getDate()).toBe(6);
        expect(lastDayOfWeek.getMonth()).toBe(0);
        expect(lastDayOfWeek.getFullYear()).toBe(2018);
      });
    });

    describe('isTimeframeUnderEndDateForWeek', () => {
      const timeframeItem = new Date(2018, 0, 7); // Jan 7, 2018

      beforeEach(() => {
        wrapper = createComponent();
      });

      it('returns true if provided timeframeItem is under epicEndDate', () => {
        const epicEndDate = new Date(2018, 0, 3); // Jan 3, 2018
        /*
          Visual illustration of the example spec:

          - Each item in mockTimeframeWeeks represents a week.
            For example, the item 2017-12-17 represents -
            the timeframe representing the week starting on Dec 17, 2017

          mockTimeframeWeeks =
          [
            2017-12-17, <- the epic starting on Jan 3, 2018 is in this timeframe
            2017-12-24,
            2017-12-31, <- the epic ending on Jan 15, 2018 is in this timeframe.
            2018-01-07, <- the provided timeframeItem (Jan 7, 2018) points to this timeframe.
            ...
          ]
        */

        wrapper = createComponent({
          epic: { ...mockEpic, endDate: epicEndDate },
        });

        expect(wrapper.vm.isTimeframeUnderEndDateForWeek(timeframeItem)).toBe(true);
      });

      it('returns false if provided timeframeItem is NOT under epicEndDate', () => {
        const epicEndDate = new Date(2018, 0, 15); // Jan 15, 2018
        /*
          Visual illustration of the example spec:

          mockTimeframeWeeks =
          [
            2017-12-17, <- the epic starting on Jan 3, 2018 is in this timeframe
            2017-12-24,
            2017-12-31,
            2018-01-07, <- the provided timeframeItem (Jan 7, 2018) points to this timeframe.
            2018-01-14, <- the epic ending on Jan 15, 2018 is in this timeframe.
            ...
          ]
        */

        wrapper = createComponent({
          epic: { ...mockEpic, endDate: epicEndDate },
        });

        expect(wrapper.vm.isTimeframeUnderEndDateForWeek(timeframeItem)).toBe(false);
      });
    });

    describe('getBarWidthForSingleWeek', () => {
      it('returns calculated bar width based on provided cellWidth and day of week', () => {
        wrapper = createComponent();

        expect(Math.floor(wrapper.vm.getBarWidthForSingleWeek(300, 1))).toBe(42); // 10% size
        expect(Math.floor(wrapper.vm.getBarWidthForSingleWeek(300, 3))).toBe(128); // 50% size
        expect(wrapper.vm.getBarWidthForSingleWeek(300, 7)).toBe(300); // Full size
      });
    });

    describe('getTimelineBarStartOffsetForWeeks', () => {
      it('returns empty string when Epic startDate is out of range', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDateOutOfRange: true },
        });

        expect(wrapper.vm.getTimelineBarStartOffsetForWeeks(wrapper.vm.epic)).toBe('');
      });

      it('returns empty string when Epic startDate is undefined and endDate is out of range', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDateUndefined: true, endDateOutOfRange: true },
        });

        expect(wrapper.vm.getTimelineBarStartOffsetForWeeks(wrapper.vm.epic)).toBe('');
      });

      it('return `left: 0;` when Epic startDate is first day of the week', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDate: mockTimeframeWeeks[0] },
        });

        expect(wrapper.vm.getTimelineBarStartOffsetForWeeks(wrapper.vm.epic)).toBe('left: 0;');
      });

      it('returns proportional `left` value based on Epic startDate and days in the week', () => {
        wrapper = createComponent({
          epic: { ...mockEpic, startDate: new Date(2018, 0, 15) },
        });

        expect(wrapper.vm.getTimelineBarStartOffsetForWeeks(wrapper.vm.epic)).toContain(
          'left: 25.7',
        );
      });

      it('starts the bar at the start of the day, so the bar ends at the end of the due date', () => {
        const epic = {
          ...mockEpic,
          startDate: new Date(2018, 0, 17), // Wednesday
          endDate: new Date(2018, 0, 20), // Saturday, same week
        };
        wrapper = createComponent({ timeframeItem: mockTimeframeWeeks[2], epic });

        const left = parseFloat(
          wrapper.vm.getTimelineBarStartOffsetForWeeks(wrapper.vm.epic).replace('left: ', ''),
        );
        const width = wrapper.vm.getTimelineBarWidthForWeeks();

        expect(left + width).toBeCloseTo(180); // Ends at the end of the week cell.
      });
    });

    describe('getTimelineBarWidthForWeeks', () => {
      it('returns calculated width value based on Epic.startDate and Epic.endDate', () => {
        wrapper = createComponent({
          timeframeItem: mockTimeframeWeeks[2],
          epic: {
            ...mockEpic,
            startDate: new Date(2018, 0, 1), // Jan 1, 2018
            endDate: new Date(2018, 1, 2), // Feb 2, 2018
          },
        });

        /*
          Visual illustration of the example spec (measured from weeks[2]):

          - Each timeframe is 180px wide.
          - The timebar width is approximately 154px + 180px + 154px, or 488px.
          - The last week includes the due date (Friday 2 Feb), so it is 6 days
            wide, not 5. [2017-12-31] covers the week of 31 Dec 2017 to 6 Jan 2018.

          mockTimeframeWeeks =
             Epic start date                                  Epic end date
             Jan 1, 2018                                      Feb 2, 2018
               .                                                   .
               .                                                   .
          [ [2017-12-31][2018-01-07][2018-01-14][2018-01-21][2018-01-28] ]
                                             <--- bar from weeks[2] --->
                                             <-- 154 --><- 180 -><- 154 ->
        */
        const expectedTimelineBarWidth = 488; // in px;

        expect(Math.floor(wrapper.vm.getTimelineBarWidthForWeeks())).toBe(expectedTimelineBarWidth);
      });
    });
  });

  describe.each`
    firstDayName  | firstDayOfWeek
    ${'Sunday'}   | ${0}
    ${'Monday'}   | ${1}
    ${'Saturday'} | ${6}
  `('timeline bar when the first day of the week is $firstDayName', ({ firstDayOfWeek }) => {
    const CELL_WIDTH = 180;
    const DAY_WIDTH = CELL_WIDTH / 7;
    let weeks;

    // Dates are given as an offset in days from the first day of `weeks[2]`.
    const dayOfWeeks2 = (offset) => {
      const date = new Date(weeks[2]);
      date.setDate(date.getDate() + offset);
      return date;
    };

    const renderBar = ({ startOffset, endOffset }) => {
      const epic = {
        ...mockEpic,
        startDate: dayOfWeeks2(startOffset),
        endDate: dayOfWeeks2(endOffset),
      };

      wrapper = createComponent({ epic, timeframe: weeks, timeframeItem: weeks[2] });

      const { style } = wrapper.find('.epic-bar').element;

      return { left: style.left, width: parseFloat(style.width) };
    };

    beforeEach(() => {
      window.gon.first_day_of_week = firstDayOfWeek;
      weeks = getTimeframeForRangeType({
        timeframeRangeType: DATE_RANGES.CURRENT_QUARTER,
        presetType: PRESET_TYPES.WEEKS,
        initialDate: mockTimeframeInitialDate,
      });
    });

    it('starts the timeline at the first day of the week', () => {
      expect(weeks[2].getDay()).toBe(firstDayOfWeek);
    });

    it('fills the cell for a bar from the first to the last day of one week', () => {
      const { left, width } = renderBar({ startOffset: 0, endOffset: 6 });

      expect(left).toBe('0px');
      expect(width).toBeCloseTo(CELL_WIDTH);
    });

    it('positions a bar that starts on the last day of the week at the end of the cell', () => {
      const { left, width } = renderBar({ startOffset: 6, endOffset: 6 });

      expect(parseFloat(left)).toBeCloseTo(6 * DAY_WIDTH);
      expect(width).toBeCloseTo(DAY_WIDTH);
    });

    it('positions a bar that starts on the second day of the week', () => {
      const { left, width } = renderBar({ startOffset: 1, endOffset: 3 });

      expect(parseFloat(left)).toBeCloseTo(DAY_WIDTH);
      expect(width).toBeCloseTo(3 * DAY_WIDTH);
    });

    it('spans the full weeks for a bar from the first day to the last day of a later week', () => {
      const { left, width } = renderBar({ startOffset: 0, endOffset: 20 });

      // Three full weeks, including the last day of the third week
      expect(left).toBe('0px');
      expect(width).toBeCloseTo(3 * CELL_WIDTH);
    });

    it('includes the due date for a bar that is due on the first day of a later week', () => {
      const { width } = renderBar({ startOffset: 0, endOffset: 14 });

      expect(width).toBeCloseTo(2 * CELL_WIDTH + DAY_WIDTH);
    });

    it.each([0, 1, 3, 6])(
      'ends a bar that starts on day %i at the end of its due date',
      (startOffset) => {
        const { left, width } = renderBar({ startOffset, endOffset: 6 });

        expect(parseFloat(left) + width).toBeCloseTo(CELL_WIDTH);
      },
    );

    it('keeps a bar that starts mid-week the same length when it ends on the last day', () => {
      const { left, width } = renderBar({ startOffset: 1, endOffset: 13 });

      expect(parseFloat(left)).toBeCloseTo(DAY_WIDTH);
      expect(width).toBeCloseTo(6 * DAY_WIDTH + 7 * DAY_WIDTH);
    });
  });
});
