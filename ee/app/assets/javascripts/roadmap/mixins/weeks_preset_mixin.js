import { cloneDate } from '~/lib/utils/datetime_utility';

import { DAYS_IN_WEEK } from '../constants';

export default {
  methods: {
    /**
     * Return zero-based position of a weekday (`Date#getDay`) within the
     * current timeframe week, which starts on the "First day of the week"
     * preference (Sunday, Monday or Saturday).
     */
    getDayIndexInWeek(day) {
      return (day - this.timeframeItem.getDay() + DAYS_IN_WEEK) % DAYS_IN_WEEK;
    },
    /**
     * Check if current epic starts within current week (timeline cell)
     */
    hasStartDateForWeek(timeframeItem) {
      const firstDayOfWeek = timeframeItem;
      const lastDayOfWeek = cloneDate(timeframeItem);
      lastDayOfWeek.setDate(lastDayOfWeek.getDate() + 6);

      return (
        this.startDateValues.time >= firstDayOfWeek.getTime() &&
        this.startDateValues.time <= lastDayOfWeek.getTime()
      );
    },
    /**
     * Return last date of the week from provided timeframeItem
     */
    getLastDayOfWeek(timeframeItem) {
      const lastDayOfWeek = cloneDate(timeframeItem);
      lastDayOfWeek.setDate(lastDayOfWeek.getDate() + 6);
      return lastDayOfWeek;
    },
    /**
     * Check if current epic ends within current week (timeline cell)
     */
    isTimeframeUnderEndDateForWeek(timeframeItem) {
      const lastDayOfWeek = this.getLastDayOfWeek(timeframeItem);
      return this.endDateValues.time <= lastDayOfWeek.getTime();
    },
    /**
     * Return timeline bar width for current week (timeline cell) based on
     * cellWidth, days in week (7) and day of the week (non-zero based index)
     */
    getBarWidthForSingleWeek(cellWidth, day) {
      const dayWidth = cellWidth / 7;
      const barWidth = day === 7 ? cellWidth : dayWidth * day;

      return Math.min(cellWidth, barWidth);
    },
    /**
     * In case startDate for any epic is undefined or is out of range
     * for current timeframe, we have to provide specific offset while
     * positioning it to ensure that;
     *
     * 1. Timeline bar starts at correct position based on start date.
     * 2. Bar starts at the start of the start date's day, so a bar ends at the end of its due date.
     * 3. A "triangle" shape is shown at the beginning of timeline bar
     *    when startDate is out of range.
     *
     * Implementation of this method is identical to
     * MonthsPresetMixin#getTimelineBarStartOffsetForMonths
     */
    getTimelineBarStartOffsetForWeeks(roadmapItem) {
      const daysInWeek = 7;
      const dayWidth = this.$options.cellWidth / daysInWeek;
      const startDate = this.getDayIndexInWeek(this.startDateValues.day) + 1;

      if (
        roadmapItem.startDateOutOfRange ||
        (roadmapItem.startDateUndefined && roadmapItem.endDateOutOfRange)
      ) {
        return '';
      }
      if (startDate === 1) {
        /* eslint-disable-next-line @gitlab/require-i18n-strings */
        return 'left: 0;';
      }

      /* eslint-disable-next-line @gitlab/require-i18n-strings */
      return `left: ${(startDate - 1) * dayWidth}px;`;
    },
    /**
     * This method is externally only called when current timeframe cell has timeline
     * bar to show. So when this method is called, we iterate over entire timeframe
     * array starting from current timeframeItem.
     *
     * For eg;
     *  If timeframe range for 6 weeks is;
     *    May 27, Jun 3, Jun 10, Jun 17, Jun 24, Jul 1
     *
     *  And if Epic starts in May 30 and ends on June 20.
     *
     *  Then this method will iterate over timeframe as;
     *    May 27 => Jun 17
     *  And will add up width(see 1.) for timeline bar for each week in iteration
     *  based on provided start and end dates.
     *
     *  1. Width from date is calculated by totalWidthCell / totalDaysInWeek = widthOfSingleDay
     *     and then dayOfWeek x widthOfSingleDay = totalBarWidth
     *
     * Implementation of this method is identical to
     * MonthsPresetMixin#getTimelineBarWidthForMonths
     */
    getTimelineBarWidthForWeeks() {
      let timelineBarWidth = 0;

      const indexOfCurrentWeek = this.timeframe.indexOf(this.timeframeItem);
      const { cellWidth } = this.$options;
      const startDay = this.getDayIndexInWeek(this.startDateValues.day);
      const endDay = this.getDayIndexInWeek(this.endDateValues.day);

      for (let i = indexOfCurrentWeek; i < this.timeframe.length; i += 1) {
        if (i === indexOfCurrentWeek) {
          if (this.isTimeframeUnderEndDateForWeek(this.timeframe[i])) {
            timelineBarWidth += this.getBarWidthForSingleWeek(cellWidth, endDay - startDay + 1);
            break;
          } else {
            timelineBarWidth += this.getBarWidthForSingleWeek(cellWidth, DAYS_IN_WEEK - startDay);
          }
        } else if (this.isTimeframeUnderEndDateForWeek(this.timeframe[i])) {
          // endDay is zero-based, so +1 includes the due date itself.
          timelineBarWidth += this.getBarWidthForSingleWeek(cellWidth, endDay + 1);
          break;
        } else {
          timelineBarWidth += this.getBarWidthForSingleWeek(cellWidth, DAYS_IN_WEEK);
        }
      }

      return timelineBarWidth;
    },
  },
};
