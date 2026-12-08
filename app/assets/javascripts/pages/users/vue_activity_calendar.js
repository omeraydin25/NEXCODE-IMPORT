import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import ActivityCalendar from '~/profile/components/activity_calendar.vue';

export const initVueActivityCalendar = () => {
  const el = document.getElementById('js-vue-activity-calendar');

  if (!el) {
    return null;
  }

  const {
    username,
    calendarActivitiesPath,
    activityPath,
    viewAllActivityPath,
    isCurrentUserProfile,
    emptyStateSvgPath,
    newGroupPath,
    exploreGroupsPath,
    utcOffset,
  } = el.dataset;

  return initVueApp({
    el,
    name: 'VueActivityCalendarRoot',
    provide: {
      username,
      userCalendarActivitiesPath: calendarActivitiesPath,
      userActivityPath: activityPath,
      viewAllActivityPath,
      isCurrentUserProfile: parseBoolean(isCurrentUserProfile),
      emptyStateSvgPath,
      newGroupPath,
      exploreGroupsPath,
      utcOffset,
    },
    component: ActivityCalendar,
  });
};
