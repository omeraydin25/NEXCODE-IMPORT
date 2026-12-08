import { GlChart } from '@gitlab/ui/src/charts';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ResolvedBySourceChart from 'ee/security_dashboard/components/charts/resolved_by_source_chart.vue';

const AI_SLICE_STYLE = {
  itemStyle: { color: 'rgba(97, 122, 226, 0.2)', borderColor: '#617ae2', borderWidth: 1 },
  emphasis: { itemStyle: { color: 'rgba(97, 122, 226, 0.4)' } },
};
const HUMAN_SLICE_STYLE = {
  itemStyle: { color: 'rgba(165, 163, 163, 0.2)', borderColor: '#a5a3a3', borderWidth: 1 },
  emphasis: { itemStyle: { color: 'rgba(165, 163, 163, 0.4)' } },
};

describe('ResolvedBySourceChart', () => {
  let wrapper;

  const createComponent = ({ counts = [] } = {}) => {
    wrapper = shallowMountExtended(ResolvedBySourceChart, {
      propsData: { counts },
    });
  };

  const findChart = () => wrapper.findComponent(GlChart);
  const findDonut = () => wrapper.findByTestId('resolved-by-source-donut');
  const findTotal = () => wrapper.findByTestId('resolved-by-source-total');
  const findLegendItems = () => wrapper.findAllByTestId('resolved-by-source-legend-item');
  const findEmptyState = () => wrapper.findByTestId('resolved-by-source-empty-state');
  const findDescription = () => wrapper.findByTestId('resolved-by-source-description');
  const pieSeries = () => findChart().props('options').series[0];

  describe('with counts per source', () => {
    beforeEach(() => {
      createComponent({
        counts: [
          { source: 'HUMAN', count: 2000 },
          { source: 'AI', count: 450 },
        ],
      });
    });

    it('shows the total number of resolved vulnerabilities in the center', () => {
      expect(findTotal().text()).toBe('2,450');
    });

    it('lists the sources in legend order with their percentages', () => {
      expect(findLegendItems().wrappers.map((item) => item.text().replace(/\s+/g, ' '))).toEqual([
        'AI 18%',
        'Human 82%',
      ]);
    });

    it('plots each source with a translucent fill and a solid border in its color', () => {
      expect(pieSeries().data).toEqual([
        { name: 'AI', value: 450, ...AI_SLICE_STYLE },
        { name: 'Human', value: 2000, ...HUMAN_SLICE_STYLE },
      ]);
    });

    it('formats the tooltip with the count and percentage', () => {
      const { formatter } = findChart().props('options').tooltip;

      expect(formatter({ dataIndex: 1 })).toBe('Human: 2,000 (82%)');
    });

    it('describes the chart for screen readers', () => {
      expect(findDonut().attributes()).toMatchObject({
        role: 'img',
        'aria-label': 'Resolved vulnerabilities by source',
        'aria-describedby': findDescription().attributes('id'),
      });
      expect(findDescription().attributes('id')).toMatch(/^resolved-by-source-description-/);
      expect(findDescription().text()).toContain('2,450 vulnerabilities resolved');
      expect(findDescription().text()).toContain('AI: 450 (18%)');
    });
  });

  it('rounds the percentages so they add up to 100%', () => {
    createComponent({
      counts: [
        { source: 'AI', count: 101 },
        { source: 'HUMAN', count: 99 },
      ],
    });

    expect(findLegendItems().wrappers.map((item) => item.text().replace(/\s+/g, ' '))).toEqual([
      'AI 51%',
      'Human 49%',
    ]);
  });

  it('shows <1% and >99% for a visible slice that rounds to 0% or 100%', () => {
    createComponent({
      counts: [
        { source: 'AI', count: 1 },
        { source: 'HUMAN', count: 999 },
      ],
    });

    expect(findLegendItems().wrappers.map((item) => item.text().replace(/\s+/g, ' '))).toEqual([
      'AI <1%',
      'Human >99%',
    ]);
    expect(findChart().props('options').tooltip.formatter({ dataIndex: 0 })).toBe('AI: 1 (&lt;1%)');
    expect(findDescription().text()).toContain('AI: 1 (<1%)');
    expect(pieSeries().minAngle).toBeGreaterThan(pieSeries().padAngle);
  });

  it('ignores a source it does not know', () => {
    createComponent({
      counts: [
        { source: 'NEW_SOURCE', count: 5 },
        { source: 'AI', count: 1 },
      ],
    });

    expect(findTotal().text()).toBe('1');
    expect(pieSeries().data).toEqual([{ name: 'AI', value: 1, ...AI_SLICE_STYLE }]);
  });

  it('keeps a source missing from the counts in the legend but not in the donut', () => {
    createComponent({ counts: [{ source: 'HUMAN', count: 3 }] });

    expect(findLegendItems().wrappers.map((item) => item.text().replace(/\s+/g, ' '))).toEqual([
      'AI 0%',
      'Human 100%',
    ]);
    expect(pieSeries()).toMatchObject({
      data: [{ name: 'Human', value: 3 }],
      padAngle: 0,
    });
  });

  it('shows the empty state when nothing was resolved', () => {
    createComponent({ counts: [{ source: 'AI', count: 0 }] });

    expect(findEmptyState().text()).toBe('No vulnerabilities resolved in this period');
    expect(findChart().exists()).toBe(false);
  });
});
