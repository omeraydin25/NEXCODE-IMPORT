import { GlSingleStat } from '@gitlab/ui/src/charts';
import { shallowMount } from '@vue/test-utils';
import MetricTile from '~/analytics/shared/components/metric_tile.vue';
import MetricPopover from '~/analytics/shared/components/metric_popover.vue';
import { visitUrl } from '~/lib/utils/url_utility';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

describe('MetricTile', () => {
  let wrapper;

  const metric = {
    identifier: 'issues',
    value: '10',
    label: 'New issues',
    description: 'Number of new issues created',
  };

  const createComponent = (props = {}) => {
    wrapper = shallowMount(MetricTile, {
      propsData: {
        metric,
        namespacePath: 'foo',
        ...props,
      },
    });
  };

  const findSingleStat = () => wrapper.findComponent(GlSingleStat);
  const findPopover = () => wrapper.findComponent(MetricPopover);

  describe.each`
    isProjectNamespace | expectedURL
    ${false}           | ${'/groups/foo/-/issues_analytics'}
    ${true}            | ${'/foo/-/analytics/issues_analytics'}
  `(
    'metric has links and isProjectNamespace=$isProjectNamespace',
    ({ isProjectNamespace, expectedURL }) => {
      beforeEach(() => {
        createComponent({ isProjectNamespace });
      });

      it('visits the correct URL on click', () => {
        findSingleStat().vm.$emit('click');

        expect(visitUrl).toHaveBeenCalledWith(expectedURL);
      });

      it('passes correct URL to popover', () => {
        expect(findPopover().props('metricUrl')).toBe(expectedURL);
      });
    },
  );
});
