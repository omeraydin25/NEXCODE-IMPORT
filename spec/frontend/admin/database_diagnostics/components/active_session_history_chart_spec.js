import { GlAreaChart } from '@gitlab/ui/src/charts';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ActiveSessionHistoryChart from '~/admin/database_diagnostics/components/active_session_history_chart.vue';

const at = (time) => new Date(`2026-10-15T${time}:00Z`).getTime();

describe('ActiveSessionHistoryChart component', () => {
  let wrapper;
  let zr;
  let zrHandlers;
  let chart;

  const series = [
    {
      name: 'Lock',
      data: [
        ['2026-10-15T09:10:00Z', 4],
        ['2026-10-15T09:11:00Z', 4],
      ],
    },
    {
      name: 'CPU*',
      data: [
        ['2026-10-15T09:10:00Z', 0.5],
        ['2026-10-15T09:11:00Z', 0.5],
      ],
    },
  ];

  const createComponent = ({ props = {}, stubs = {} } = {}) => {
    wrapper = shallowMountExtended(ActiveSessionHistoryChart, {
      propsData: { series, ...props },
      stubs,
    });
  };

  const findAreaChart = () => wrapper.findComponent(GlAreaChart);

  const createChart = ({ inPlot = true, value = [0, 0], visible = [0, 1] } = {}) => {
    zrHandlers = {};
    zr = {
      on: jest.fn((event, handler) => {
        zrHandlers[event] = handler;
      }),
      off: jest.fn(),
      setCursorStyle: jest.fn(),
      trigger: jest.fn(),
    };
    const unnamedSelectionSeries = { name: undefined };
    const modelSeries = [...series.map(({ name }) => ({ name })), unnamedSelectionSeries];
    chart = {
      getZr: () => zr,
      containPixel: jest.fn(() => inPlot),
      convertFromPixel: jest.fn(() => value),
      getModel: () => ({
        getCurrentSeriesIndices: () => [...visible, 2],
        getSeriesByIndex: (index) => modelSeries[index],
      }),
    };
    findAreaChart().vm.$emit('created', chart);
  };

  describe('rendering', () => {
    beforeEach(() => {
      createComponent();
    });

    it('stacks the wait event types, with a plain legend', () => {
      expect(findAreaChart().props('data')).toMatchObject(
        series.map(({ name, data }) => ({
          name,
          data,
          stack: 'active-sessions',
          showSymbol: false,
        })),
      );
      expect(findAreaChart().props('includeLegendAvgMax')).toBe(false);
    });

    it('fills the bands and draws no lines, so the last wait event type does not outline the total', () => {
      expect(findAreaChart().props('data')).toMatchObject(
        series.map(() => ({ lineStyle: { opacity: 0 }, areaStyle: { opacity: 1 } })),
      );
    });

    it('keeps the shade of every band when the pointer moves over the chart', () => {
      expect(findAreaChart().props('data')).toMatchObject(
        series.map(() => ({ emphasis: { disabled: true } })),
      );
    });

    it('draws the bands below the grid lines and the marked minutes, so they do not cover them', () => {
      expect(
        findAreaChart()
          .props('data')
          .map(({ z }) => z),
      ).toEqual([-1, -1]);
    });

    it('labels loads under one session as plain numbers, not as 10m', () => {
      expect(findAreaChart().props('option').yAxis.axisLabel.formatter(0.01)).toBe('0.01');
    });

    it('scales to at least one session, so a nearly idle database stays small', () => {
      const { max } = findAreaChart().props('option').yAxis;

      expect(max({ max: 0.03 })).toBe(1);
      expect(max({ max: 26 })).toBeNull();
    });

    it('describes the chart for screen readers', () => {
      expect(findAreaChart().props('option').aria.label.description).toBe(
        'Average active sessions per minute, stacked by wait event type. The wait event types table lists the load of each type over the whole time range.',
      );
    });

    it('marks no minutes, keeping the series so a cleared selection is removed', () => {
      expect(findAreaChart().props('option').series[0].markArea.data).toEqual([]);
    });
  });

  describe('with selected minutes', () => {
    beforeEach(() => {
      createComponent({ props: { selection: { from: at('09:10'), to: at('09:15') } } });
    });

    it('marks them', () => {
      expect(findAreaChart().props('option').series[0].markArea.data).toEqual([
        [{ xAxis: at('09:10') }, { xAxis: at('09:15') }],
      ]);
    });
  });

  describe('when the plot is clicked', () => {
    beforeEach(() => {
      createComponent();
    });

    it.each`
      description                     | load   | waitEventType
      ${'the bottom band'}            | ${2}   | ${'Lock'}
      ${'a band higher in the stack'} | ${4.2} | ${'CPU*'}
      ${'no band above the stack'}    | ${6}   | ${null}
    `('selects the nearest minute and $description', ({ load, waitEventType }) => {
      createChart({ value: [at('09:10') + 20 * 1000, load] });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });

      expect(chart.convertFromPixel).toHaveBeenCalledWith('grid', [100, 50]);
      expect(wrapper.emitted('select')).toEqual([
        [{ time: at('09:10'), waitEventType, visibleWaitEventTypes: ['Lock', 'CPU*'] }],
      ]);
    });

    it('selects the next minute when the click is nearer to it', () => {
      createChart({ value: [at('09:10') + 40 * 1000, 2] });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });

      expect(wrapper.emitted('select')).toEqual([
        [{ time: at('09:11'), waitEventType: 'Lock', visibleWaitEventTypes: ['Lock', 'CPU*'] }],
      ]);
    });

    it('selects the band at the last minute', () => {
      createChart({ value: [at('09:11'), 2] });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });

      expect(wrapper.emitted('select')).toEqual([
        [{ time: at('09:11'), waitEventType: 'Lock', visibleWaitEventTypes: ['Lock', 'CPU*'] }],
      ]);
    });

    it('leaves wait event types hidden in the legend out of the stack', () => {
      createChart({ value: [at('09:10'), 0.3], visible: [1] });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });

      expect(wrapper.emitted('select')).toEqual([
        [{ time: at('09:10'), waitEventType: 'CPU*', visibleWaitEventTypes: ['CPU*'] }],
      ]);
    });

    it('ignores clicks outside the plot', () => {
      createChart({ inPlot: false });
      zrHandlers.click({ offsetX: 5, offsetY: 5 });

      expect(chart.convertFromPixel).not.toHaveBeenCalled();
      expect(wrapper.emitted('select')).toBeUndefined();
    });
  });

  describe('when a click lands a third of the way between two minutes while Lock climbs from 1 to 4', () => {
    beforeEach(() => {
      createComponent({
        props: {
          series: [
            {
              name: 'Lock',
              data: [
                ['2026-10-15T09:09:00Z', 1],
                ['2026-10-15T09:10:00Z', 4],
              ],
            },
            {
              name: 'CPU*',
              data: [
                ['2026-10-15T09:09:00Z', 0.5],
                ['2026-10-15T09:10:00Z', 0.5],
              ],
            },
          ],
        },
      });
      createChart({ value: [at('09:09') + 20 * 1000, 2.25] });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });
    });

    it('selects CPU*, which is drawn from 2 to 2.5 there, and not the Lock of the earlier minute', () => {
      expect(wrapper.emitted('select')).toEqual([
        [{ time: at('09:09'), waitEventType: 'CPU*', visibleWaitEventTypes: ['Lock', 'CPU*'] }],
      ]);
    });
  });

  describe.each`
    place                 | inPlot   | cursor
    ${'inside the plot'}  | ${true}  | ${'pointer'}
    ${'outside the plot'} | ${false} | ${'default'}
  `('when the pointer moves $place', ({ inPlot, cursor }) => {
    beforeEach(() => {
      createComponent();
      createChart({ inPlot });
      zrHandlers.mousemove({ offsetX: 10, offsetY: 10 });
    });

    it(`shows a ${cursor} cursor`, () => {
      expect(zr.setCursorStyle).toHaveBeenCalledWith(cursor);
    });
  });

  describe('when the pointer leaves the chart, as when the drawer covers it', () => {
    beforeEach(() => {
      createComponent();
      createChart();
      zrHandlers.globalout();
    });

    it('hides the tooltip', () => {
      expect(zr.trigger).toHaveBeenCalledWith('mouseout', { event: {} });
    });
  });

  describe('when the chart shows hours', () => {
    beforeEach(() => {
      createComponent({ props: { hourly: true } });
      createChart({ value: [at('09:10'), 2] });
    });

    it('marks the points', () => {
      expect(
        findAreaChart()
          .props('data')
          .map(({ showSymbol }) => showSymbol),
      ).toEqual([true, true]);
    });

    it('describes the load per hour for screen readers', () => {
      expect(findAreaChart().props('option').aria.label.description).toBe(
        'Average active sessions per hour, stacked by wait event type. The wait event types table lists the load of each type over the whole time range.',
      );
    });

    it('ignores clicks, with no pointer cursor', () => {
      zrHandlers.mousemove({ offsetX: 10, offsetY: 10 });
      zrHandlers.click({ offsetX: 100, offsetY: 50 });

      expect(zr.setCursorStyle).toHaveBeenCalledWith('default');
      expect(wrapper.emitted('select')).toBeUndefined();
    });
  });

  describe('when destroyed', () => {
    beforeEach(() => {
      createComponent();
      createChart();
      wrapper.destroy();
    });

    it('stops listening to the chart', () => {
      expect(zr.off).toHaveBeenCalledWith('click', zrHandlers.click);
      expect(zr.off).toHaveBeenCalledWith('mousemove', zrHandlers.mousemove);
      expect(zr.off).toHaveBeenCalledWith('globalout', zrHandlers.globalout);
    });
  });

  describe('tooltip', () => {
    beforeEach(() => {
      createComponent({
        stubs: {
          GlAreaChart: {
            template: `<div>
              <slot name="tooltip-title" :params="{ seriesData: [{ value: ['2026-10-15T09:10:00Z', 4] }] }" />
              <slot name="tooltip-value" :value="0.5" />
              <slot name="tooltip-value" :value="null" />
            </div>`,
          },
        },
      });
    });

    it('formats the time and loads', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Oct 15, 2026, 9:10 AM 0.50 Not available');
    });
  });
});
