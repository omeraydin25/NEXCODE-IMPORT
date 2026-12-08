import { makeContainer } from 'storybook_addons/make_container';
import ResolvedBySourceChart from './resolved_by_source_chart.vue';

const panelBody = ({ width, height }) =>
  makeContainer({
    width,
    height,
    resize: 'both',
    overflow: 'auto',
    boxSizing: 'border-box',
    border: '1px solid var(--gray-200, #e5e5e5)',
  });

const DEFAULT_PANEL_SIZE = { width: '600px', height: '360px' };

export default {
  component: ResolvedBySourceChart,
  title: 'ee/security_dashboard/components/charts/resolved_by_source_chart',
};

const Template = (args, { argTypes }) => ({
  components: { ResolvedBySourceChart },
  props: Object.keys(argTypes),
  template: `<resolved-by-source-chart v-bind="$props" />`,
});

const counts = [
  { source: 'AI', count: 128 },
  { source: 'HUMAN', count: 284 },
];

export const Default = Template.bind({});
Default.args = { counts };
Default.decorators = [panelBody(DEFAULT_PANEL_SIZE)];

export const SmallPanel = Template.bind({});
SmallPanel.args = { counts };
SmallPanel.decorators = [panelBody({ width: '360px', height: '220px' })];

export const LargePanel = Template.bind({});
LargePanel.args = { counts };
LargePanel.decorators = [panelBody({ width: '800px', height: '520px' })];

export const OnlyHuman = Template.bind({});
OnlyHuman.args = {
  counts: [
    { source: 'AI', count: 0 },
    { source: 'HUMAN', count: 168 },
  ],
};
OnlyHuman.decorators = [panelBody(DEFAULT_PANEL_SIZE)];

// Hover the Human slice: the escaped tooltip must read ">99%", not "&gt;99%".
export const ClampedPercentages = Template.bind({});
ClampedPercentages.args = {
  counts: [
    { source: 'AI', count: 1 },
    { source: 'HUMAN', count: 999 },
  ],
};
ClampedPercentages.decorators = [panelBody(DEFAULT_PANEL_SIZE)];

export const UnknownSource = Template.bind({});
UnknownSource.args = {
  counts: [...counts, { source: 'AUTO_REMEDIATION', count: 40 }],
};
UnknownSource.decorators = [panelBody(DEFAULT_PANEL_SIZE)];

export const Empty = Template.bind({});
Empty.args = { counts: [] };
Empty.decorators = [panelBody(DEFAULT_PANEL_SIZE)];
