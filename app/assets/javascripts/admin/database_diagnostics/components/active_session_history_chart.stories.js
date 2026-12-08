import { activeSessionHistoryTimelines } from 'jest/admin/database_diagnostics/mock_data';
import ActiveSessionHistoryChart from './active_session_history_chart.vue';

// As in the app, a minute without samples shows no load.
const series = Object.entries(activeSessionHistoryTimelines).map(([name, timeline]) => ({
  name,
  data: timeline.map(({ bucket_start: bucketStart, avg_aas: avg }) => [bucketStart, avg ?? 0]),
}));

const hours = (loads) => loads.map((load, hour) => [`2026-10-15T0${7 + hour}:00:00Z`, load]);

const MINUTE_MS = 60 * 1000;
const MINUTES_PER_DAY = 24 * 60;

// The same jumps on every render: a value from 0 to 1 that differs from minute to minute.
const jump = (minute, typeIndex) =>
  Math.abs(Math.sin(minute * 12.9898 + typeIndex * 78.233) * 43758.5453) % 1;

// Loads have two decimals, as from pg_ash, so a rare wait event type is 0 in most minutes.
const noisyDay = (loads) =>
  Object.entries(loads).map(([name, load], typeIndex) => ({
    name,
    data: Array.from({ length: MINUTES_PER_DAY + 1 }, (_, minute) => [
      new Date(new Date('2026-10-15T00:00:00Z').getTime() + minute * MINUTE_MS).toISOString(),
      Math.round(load * (0.4 + 2 * jump(minute, typeIndex) ** 3) * 100) / 100,
    ]),
  }));

export default {
  title: 'admin/database_diagnostics/components/active_session_history_chart',
  component: ActiveSessionHistoryChart,
  argTypes: {
    series: { control: false },
    selection: { control: false },
  },
};

const Template = (args, { argTypes }) => ({
  props: Object.keys(argTypes),
  components: { ActiveSessionHistoryChart },
  template: '<active-session-history-chart v-bind="$props" />',
});

// Lock is busiest from 09:10 to 09:14, and no minute is sampled at 09:30.
export const Default = Template.bind({});
Default.args = { series };

// The current hour has no summary yet, so it stays empty.
export const Hourly = Template.bind({});
Hourly.args = {
  series: [
    { name: 'Lock', data: hours([2, 2, null]) },
    { name: 'CPU*', data: hours([1, 0, null]) },
  ],
  hourly: true,
};

// A day of minutes on a busy instance: more points than pixels, and Lock is 0 in most minutes.
export const NoisyDay = Template.bind({});
NoisyDay.args = {
  series: noisyDay({
    Client: 1,
    'CPU*': 0.4,
    IO: 0.3,
    IdleTx: 0.1,
    LWLock: 0.02,
    IPC: 0.004,
    Lock: 0.003,
  }),
};

// The 5 minutes whose queries are shown are marked.
export const WithSelection = Template.bind({});
WithSelection.args = {
  series,
  selection: {
    from: new Date('2026-10-15T09:10:00Z').getTime(),
    to: new Date('2026-10-15T09:15:00Z').getTime(),
  },
};
