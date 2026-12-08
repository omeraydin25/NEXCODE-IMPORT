import Vue from 'vue';
import VueApollo from 'vue-apollo';

import createMockApollo from 'helpers/mock_apollo_helper';

import MilestoneItemComponent from 'ee/roadmap/components/milestone_item.vue';
import { DATE_RANGES, PRESET_TYPES } from 'ee/roadmap/constants';
import { getTimeframeForRangeType } from 'ee/roadmap/utils/roadmap_utils';
import { mockTimeframeInitialDate, mockMilestone2 } from 'ee_jest/roadmap/mock_data';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { setLocalSettingsInCache } from '../local_cache_helpers';

Vue.use(VueApollo);

const mockTimeframeMonths = getTimeframeForRangeType({
  timeframeRangeType: DATE_RANGES.THREE_YEARS,
  presetType: PRESET_TYPES.MONTHS,
  initialDate: mockTimeframeInitialDate,
});

const apolloProvider = createMockApollo();
setLocalSettingsInCache(apolloProvider, {
  presetType: PRESET_TYPES.MONTHS,
  timeframe: mockTimeframeMonths,
});

describe('MilestoneItemComponent', () => {
  let wrapper;
  let roadmap;

  const findMilestoneItemWrapper = () => wrapper.findByTestId('milestone-item-wrapper');
  const findHoverLine = () => wrapper.findByTestId('milestone-hover-line');

  const createComponent = ({ milestone = mockMilestone2 } = {}) => {
    wrapper = shallowMountExtended(MilestoneItemComponent, {
      propsData: {
        milestone,
        timeframeItem: mockTimeframeMonths[16], // timeframe item where milestone begins,
      },
      apolloProvider,
      attachTo: roadmap?.appendChild(document.createElement('div')),
    });
  };

  it('does not render milestone wrapper if there is no start date for current preset', () => {
    createComponent({ milestone: { ...mockMilestone2, startDate: new Date(2020, 1, 1) } });

    expect(findMilestoneItemWrapper().exists()).toBe(false);
  });

  describe('when there is valid start date', () => {
    it('adds `start-date-undefined` class to milestone wrapper if start date is undefined', () => {
      createComponent({ milestone: { ...mockMilestone2, startDateUndefined: true } });

      expect(findMilestoneItemWrapper().classes('start-date-undefined')).toBe(true);
    });

    it('adds `end-date-undefined` class to milestone wrapper if end date is undefined', () => {
      createComponent({ milestone: { ...mockMilestone2, endDateUndefined: true } });

      expect(findMilestoneItemWrapper().classes('end-date-undefined')).toBe(true);
    });
  });

  describe('hover line height', () => {
    const originalInnerHeight = window.innerHeight;
    let contentHeight;
    let lineTop;

    beforeEach(() => {
      window.innerHeight = 800;
      contentHeight = 600;
      lineTop = 550;
      roadmap = document.createElement('div');
      roadmap.className = 'js-roadmap-shell';
      document.body.appendChild(roadmap);
      jest.spyOn(roadmap, 'getBoundingClientRect').mockReturnValue({ top: 100 });

      createComponent();

      jest.spyOn(wrapper.element, 'getBoundingClientRect').mockReturnValue({ y: 100 });
      jest.spyOn(findHoverLine().element, 'getBoundingClientRect').mockImplementation(() => ({
        top: lineTop,
      }));
      Object.defineProperty(roadmap, 'scrollHeight', {
        get: () =>
          Math.round(
            Math.max(
              contentHeight,
              lineTop -
                100 +
                roadmap.scrollTop +
                Number.parseFloat(findHoverLine().element.style.height || 0),
            ),
          ),
      });
    });

    afterEach(() => {
      window.innerHeight = originalInnerHeight;
      roadmap.remove();
      roadmap = null;
    });

    it('ends the line at the bottom of short roadmap content', async () => {
      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('150px');
    });

    it('keeps the existing viewport limit on long roadmaps', async () => {
      contentHeight = 2000;

      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('684px');
    });

    it('accounts for the roadmap scroll position', async () => {
      roadmap.scrollTop = 200;
      lineTop = 350;

      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('150px');
    });

    it('recalculates when more epics load after the first hover', async () => {
      await findMilestoneItemWrapper().trigger('mouseenter');
      await findMilestoneItemWrapper().trigger('mouseleave');
      contentHeight = 900;

      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('450px');
    });

    it('excludes the previous hover line when content shrinks', async () => {
      await findMilestoneItemWrapper().trigger('mouseenter');
      await findMilestoneItemWrapper().trigger('mouseleave');
      contentHeight = 500;

      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('50px');
    });

    it('clamps the line height to zero when rounding puts its top below the content', async () => {
      contentHeight = 400;
      lineTop = 550.4;

      await findMilestoneItemWrapper().trigger('mouseenter');

      expect(findHoverLine().element.style.height).toBe('0px');
    });
  });
});
